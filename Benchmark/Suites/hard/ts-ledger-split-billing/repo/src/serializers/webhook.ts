import type { WebhookDelivery, WebhookEndpoint } from "../webhooks/webhook.ts";

/** An endpoint as the API returns it. The secret is only shown when it is new: on create and on roll. */
export function serializeEndpoint(endpoint: WebhookEndpoint, showSecret = false): Record<string, unknown> {
  return {
    id: endpoint.id,
    object: "webhook_endpoint",
    url: endpoint.url,
    description: endpoint.description,
    events: endpoint.events,
    active: endpoint.active,
    ...(showSecret ? { secret: endpoint.secret } : {}),
    created_at: endpoint.created_at,
  };
}

export function serializeDelivery(delivery: WebhookDelivery): Record<string, unknown> {
  return {
    id: delivery.id,
    object: "webhook_delivery",
    endpoint: delivery.endpoint_id,
    event: delivery.event_id,
    event_type: delivery.event_type,
    status: delivery.status,
    attempts: delivery.attempts,
    next_attempt_at: delivery.next_attempt_at,
    last_attempt_at: delivery.last_attempt_at,
    last_status: delivery.last_status,
    last_error: delivery.last_error,
    created_at: delivery.created_at,
  };
}
