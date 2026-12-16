import { toIsoInstant } from "../util/dates.ts";
import type { Deps } from "../deps.ts";
import type { LedgerEvent } from "../events/event.ts";
import type { Store } from "../store/store.ts";
import { retryAt } from "./retry.ts";
import { endpointGone } from "./service.ts";
import { signatureHeader } from "./signing.ts";
import type { WebhookDelivery, WebhookEndpoint } from "./webhook.ts";

export interface OutgoingRequest {
  url: string;
  headers: Record<string, string>;
  body: string;
}

/** What an endpoint answered: the status, and the headers with their names in lower case, as fetch gives them. */
export interface SendResult {
  status: number;
  headers: Record<string, string>;
}

/** Sends one request and gives the endpoint's answer. Throws if there was no answer. */
export type Sender = (request: OutgoingRequest) => Promise<SendResult>;

export const TIMEOUT_MS = 10_000;

/** The real sender, with node's fetch. Redirects are not followed: an endpoint must answer itself. */
export const fetchSender: Sender = async (request) => {
  const response = await fetch(request.url, {
    method: "POST",
    headers: request.headers,
    body: request.body,
    redirect: "manual",
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  await response.body?.cancel();
  return { status: response.status, headers: Object.fromEntries(response.headers) };
};

export function eventPayload(event: LedgerEvent): string {
  return JSON.stringify({ id: event.id, object: "event", type: event.type, subject: event.subject, data: event.data, created_at: event.created_at });
}

export function deliveryRequest(delivery: WebhookDelivery, endpoint: WebhookEndpoint, event: LedgerEvent, at: Date): OutgoingRequest {
  const body = eventPayload(event);
  return {
    url: endpoint.url,
    headers: {
      "content-type": "application/json",
      "user-agent": "Ledger-Webhooks/4",
      "ledger-delivery": delivery.id,
      "ledger-event-type": event.type,
      "ledger-signature": signatureHeader(body, endpoint.secret, at),
    },
    body,
  };
}

export interface DispatchReport {
  attempted: number;
  succeeded: number;
  retrying: number;
  failed: number;
}

function describe(error: unknown): string {
  if (error instanceof Error) {
    const cause = error.cause instanceof Error ? `: ${error.cause.message}` : "";
    return `${error.name === "TimeoutError" ? "timed out" : error.message}${cause}`.slice(0, 500);
  }
  return String(error).slice(0, 500);
}

/**
 * Each endpoint's line, per store: the work of the runs that send to it, one after another. Runs can overlap
 * (`serve` starts one every `webhook_interval_seconds`, and slow endpoints can make a run take longer than
 * that), so a run joins the end of an endpoint's line rather than send to it beside another run. Every
 * endpoint has a line of its own, so a run that waits for one endpoint still sends to the others at once.
 */
const lines = new WeakMap<Store, Map<string, Promise<void>>>();

function lineOf(store: Store, endpointId: string): { after: Promise<void>; join(work: Promise<void>): void } {
  let byEndpoint = lines.get(store);
  if (byEndpoint === undefined) {
    byEndpoint = new Map();
    lines.set(store, byEndpoint);
  }
  const map = byEndpoint;
  return {
    after: map.get(endpointId) ?? Promise.resolve(),
    join(work: Promise<void>) {
      map.set(endpointId, work);
      work.finally(() => {
        if (map.get(endpointId) === work) map.delete(endpointId);
      }).catch(() => {});
    },
  };
}

function byDue(a: WebhookDelivery, b: WebhookDelivery): number {
  return a.next_attempt_at! < b.next_attempt_at! ? -1 : a.next_attempt_at! > b.next_attempt_at! ? 1 : a.id < b.id ? -1 : 1;
}

/** The pending deliveries that are due, oldest first; only those of one endpoint when it is given. */
function dueDeliveries(store: Store, nowText: string, endpointId?: string): WebhookDelivery[] {
  return store.webhookDeliveries
    .all()
    .filter((delivery) => endpointId === undefined || delivery.endpoint_id === endpointId)
    .filter((delivery) => delivery.status === "pending" && delivery.next_attempt_at !== null && delivery.next_attempt_at <= nowText)
    .sort(byDue);
}

/**
 * Sends every pending delivery that is due, and records how each went. Endpoints are sent to in parallel,
 * so that a slow one holds up no other; each endpoint gets one request at a time, its deliveries oldest
 * first. `ledger webhooks deliver` runs it, and so does a timer in `serve`. A delivery whose endpoint or
 * event is gone fails without being sent.
 */
export async function deliverDue(deps: Deps, send: Sender = fetchSender): Promise<DispatchReport> {
  const report: DispatchReport = { attempted: 0, succeeded: 0, retrying: 0, failed: 0 };
  const now = deps.clock.now();
  const endpointIds = new Set(dueDeliveries(deps.store, toIsoInstant(now)).map((delivery) => delivery.endpoint_id));
  const work = [...endpointIds].map((endpointId) => {
    const line = lineOf(deps.store, endpointId);
    const mine = line.after.then(() => deliverToEndpoint(deps, endpointId, send, now, report));
    line.join(mine);
    return mine;
  });
  await Promise.all(work);
  return report;
}

/**
 * Sends an endpoint's due deliveries one at a time, oldest first. The next one is looked up afresh each
 * time, so that what an earlier run sent, or what failed while this run waited, is not sent again.
 */
async function deliverToEndpoint(deps: Deps, endpointId: string, send: Sender, now: Date, report: DispatchReport): Promise<void> {
  const nowText = toIsoInstant(now);
  for (;;) {
    const [delivery] = dueDeliveries(deps.store, nowText, endpointId);
    if (delivery === undefined) return;
    const endpoint = deps.store.webhookEndpoints.get(endpointId);
    const event = deps.store.events.get(delivery.event_id);
    if (!endpoint || !endpoint.active || !event) {
      deps.store.webhookDeliveries.update({
        ...delivery,
        status: "failed",
        next_attempt_at: null,
        last_error: !endpoint ? "endpoint deleted" : !event ? "event missing" : "endpoint disabled",
      });
      report.failed += 1;
      continue;
    }
    report.attempted += 1;
    let answer: SendResult | null = null;
    let error: string | null = null;
    try {
      answer = lowerCaseNames(await send(deliveryRequest(delivery, endpoint, event, now)));
    } catch (thrown) {
      error = describe(thrown);
    }
    if (deps.store.webhookDeliveries.get(delivery.id) === undefined) continue;
    record(deps, delivery, answer, error, now, report);
  }
}

/** The answer with its header names in lower case, whoever sent it. */
function lowerCaseNames(answer: SendResult): SendResult {
  const headers: Record<string, string> = {};
  for (const [name, value] of Object.entries(answer.headers ?? {})) headers[name.toLowerCase()] = value;
  return { status: answer.status, headers };
}

/** Records one try: success, a retry on the schedule, or failure. */
function record(
  deps: Deps,
  delivery: WebhookDelivery,
  answer: SendResult | null,
  error: string | null,
  now: Date,
  report: DispatchReport,
): void {
  const attempts = delivery.attempts + 1;
  if (answer !== null && (answer.status < 200 || answer.status > 299)) error = `answered ${answer.status}`;
  const updated: WebhookDelivery = {
    ...delivery,
    attempts,
    last_attempt_at: toIsoInstant(now),
    last_status: answer === null ? null : answer.status,
    last_error: error,
  };
  if (error === null) {
    updated.status = "succeeded";
    updated.next_attempt_at = null;
    report.succeeded += 1;
  } else {
    const next = retryAt(attempts, now, answer);
    updated.status = next === null ? "failed" : "pending";
    updated.next_attempt_at = next === null ? null : toIsoInstant(next);
    if (next === null) report.failed += 1;
    else report.retrying += 1;
  }
  deps.store.webhookDeliveries.update(updated);
  // 410 Gone: the endpoint is not coming back. It is disabled, and what is still waiting for it fails.
  if (updated.status === "failed" && updated.last_status === 410) endpointGone(deps, delivery.endpoint_id);
}
