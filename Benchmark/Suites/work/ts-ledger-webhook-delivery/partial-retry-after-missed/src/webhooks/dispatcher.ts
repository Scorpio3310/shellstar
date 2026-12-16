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
 * The endpoints that a run is sending to right now, per store. Runs can overlap: `serve` starts one every
 * `webhook_interval_seconds`, and a run that waits on slow endpoints can take longer than that. A run takes
 * an endpoint for as long as it sends to it, so that the endpoint gets one request at a time, oldest first;
 * another run leaves that endpoint alone, sends to the others, and what it left is sent by a later run.
 * An endpoint is taken and checked in one step, with no `await` between, so two runs can't both take it.
 */
const busy = new WeakMap<Store, Set<string>>();

function busyIn(store: Store): Set<string> {
  let ids = busy.get(store);
  if (ids === undefined) {
    ids = new Set();
    busy.set(store, ids);
  }
  return ids;
}

function isDue(delivery: WebhookDelivery, nowText: string): boolean {
  return delivery.status === "pending" && delivery.next_attempt_at !== null && delivery.next_attempt_at <= nowText;
}

/** The pending deliveries that are due, oldest first. */
function dueDeliveries(store: Store, nowText: string): WebhookDelivery[] {
  return store.webhookDeliveries
    .all()
    .filter((delivery) => isDue(delivery, nowText))
    .sort((a, b) => (a.next_attempt_at! < b.next_attempt_at! ? -1 : a.next_attempt_at! > b.next_attempt_at! ? 1 : a.id < b.id ? -1 : 1));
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
  const queues = new Map<string, WebhookDelivery[]>();
  for (const delivery of dueDeliveries(deps.store, toIsoInstant(now))) {
    const queue = queues.get(delivery.endpoint_id);
    if (queue === undefined) queues.set(delivery.endpoint_id, [delivery]);
    else queue.push(delivery);
  }
  await Promise.all([...queues].map(([endpointId, queue]) => deliverQueue(deps, endpointId, queue, send, now, report)));
  return report;
}

/**
 * One endpoint's due deliveries, one at a time, unless another run is sending to the endpoint. Each delivery
 * and the endpoint are read again just before the delivery is sent: while this run waited for an answer,
 * another run may have sent the delivery, and the endpoint may have been disabled, deleted or gone.
 */
async function deliverQueue(
  deps: Deps,
  endpointId: string,
  queue: readonly WebhookDelivery[],
  send: Sender,
  now: Date,
  report: DispatchReport,
): Promise<void> {
  const taken = busyIn(deps.store);
  if (taken.has(endpointId)) return;
  taken.add(endpointId);
  try {
    await sendQueue(deps, endpointId, queue, send, now, report);
  } finally {
    taken.delete(endpointId);
  }
}

async function sendQueue(
  deps: Deps,
  endpointId: string,
  queue: readonly WebhookDelivery[],
  send: Sender,
  now: Date,
  report: DispatchReport,
): Promise<void> {
  const nowText = toIsoInstant(now);
  for (const due of queue) {
    const delivery = deps.store.webhookDeliveries.get(due.id);
    if (delivery === undefined || !isDue(delivery, nowText)) continue;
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
      answer = await send(deliveryRequest(delivery, endpoint, event, now));
    } catch (thrown) {
      error = describe(thrown);
    }
    record(deps, delivery, answer, error, now, report);
  }
}

/**
 * Records one try: success, a retry on the schedule, or failure. A 410 Gone fails the delivery at once and
 * puts the endpoint out of use; the delivery is read again before it is updated, in case the endpoint was
 * deleted while the request was out.
 */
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
  const gone = answer !== null && answer.status === 410;
  if (error === null) {
    updated.status = "succeeded";
    updated.next_attempt_at = null;
    report.succeeded += 1;
  } else {
    const next = gone ? null : retryAt(attempts, now, answer);
    updated.status = next === null ? "failed" : "pending";
    updated.next_attempt_at = next === null ? null : toIsoInstant(next);
    if (next === null) report.failed += 1;
    else report.retrying += 1;
  }
  if (deps.store.webhookDeliveries.get(delivery.id) === undefined) return;
  deps.store.webhookDeliveries.update(updated);
  // 410 Gone: the endpoint is not coming back. It is disabled, and what is still waiting for it fails.
  if (gone) endpointGone(deps, delivery.endpoint_id);
}
