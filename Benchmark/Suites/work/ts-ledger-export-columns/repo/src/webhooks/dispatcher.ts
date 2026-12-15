import { toIsoInstant } from "../util/dates.ts";
import type { Deps } from "../deps.ts";
import type { LedgerEvent } from "../events/event.ts";
import { nextAttemptAfter } from "./retry.ts";
import { signatureHeader } from "./signing.ts";
import type { WebhookDelivery, WebhookEndpoint } from "./webhook.ts";

export interface OutgoingRequest {
  url: string;
  headers: Record<string, string>;
  body: string;
}

/** Sends one request and gives the status it was answered with. Throws if there was no answer. */
export type Sender = (request: OutgoingRequest) => Promise<number>;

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
  return response.status;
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
 * Sends every pending delivery that is due, one at a time and oldest first, and records how each went.
 * `ledger webhooks deliver` runs it; so can a timer in `serve`. A delivery whose endpoint or event is
 * gone fails without being sent.
 */
export async function deliverDue(deps: Deps, send: Sender = fetchSender): Promise<DispatchReport> {
  const report: DispatchReport = { attempted: 0, succeeded: 0, retrying: 0, failed: 0 };
  const now = deps.clock.now();
  const nowText = toIsoInstant(now);
  const due = deps.store.webhookDeliveries
    .all()
    .filter((delivery) => delivery.status === "pending" && delivery.next_attempt_at !== null && delivery.next_attempt_at <= nowText)
    .sort((a, b) => (a.next_attempt_at! < b.next_attempt_at! ? -1 : a.next_attempt_at! > b.next_attempt_at! ? 1 : a.id < b.id ? -1 : 1));

  for (const delivery of due) {
    const endpoint = deps.store.webhookEndpoints.get(delivery.endpoint_id);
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
    const attempts = delivery.attempts + 1;
    let status: number | null = null;
    let error: string | null = null;
    try {
      status = await send(deliveryRequest(delivery, endpoint, event, now));
      if (status < 200 || status > 299) error = `answered ${status}`;
    } catch (thrown) {
      error = describe(thrown);
    }
    const updated: WebhookDelivery = { ...delivery, attempts, last_attempt_at: nowText, last_status: status, last_error: error };
    if (error === null) {
      updated.status = "succeeded";
      updated.next_attempt_at = null;
      report.succeeded += 1;
    } else {
      const next = nextAttemptAfter(attempts, now);
      updated.status = next === null ? "failed" : "pending";
      updated.next_attempt_at = next === null ? null : toIsoInstant(next);
      if (next === null) report.failed += 1;
      else report.retrying += 1;
    }
    deps.store.webhookDeliveries.update(updated);
  }
  return report;
}
