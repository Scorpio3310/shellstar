import type { EventType } from "../events/event.ts";

/** Where events are sent, and which ones. An endpoint with no event types gets every event. */
export interface WebhookEndpoint {
  id: string;
  url: string;
  description: string | null;
  /** The event types sent to the endpoint; empty for all of them. */
  events: EventType[];
  /** Signs every delivery. Shown once, when the endpoint is created or its secret rolled. */
  secret: string;
  active: boolean;
  created_at: string;
}

export type DeliveryStatus = "pending" | "succeeded" | "failed";

/**
 * One event on its way to one endpoint. A delivery is tried until the endpoint answers with a 2xx status,
 * or until it has been tried as often as the retry schedule allows; then it has failed.
 */
export interface WebhookDelivery {
  id: string;
  endpoint_id: string;
  event_id: string;
  event_type: EventType;
  status: DeliveryStatus;
  attempts: number;
  next_attempt_at: string | null;
  last_attempt_at: string | null;
  /** The HTTP status of the last answer, or null if there was none (a timeout, a refused connection). */
  last_status: number | null;
  last_error: string | null;
  created_at: string;
}

export function wantsEvent(endpoint: WebhookEndpoint, type: EventType): boolean {
  return endpoint.active && (endpoint.events.length === 0 || endpoint.events.includes(type));
}
