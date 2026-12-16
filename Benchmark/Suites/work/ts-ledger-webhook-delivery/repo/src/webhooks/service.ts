import { randomBytes } from "node:crypto";
import { NotFoundError, ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { EVENT_TYPES, isEventType } from "../events/event.ts";
import type { EventType, LedgerEvent } from "../events/event.ts";
import { newestFirst, paginate } from "../store/page.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import { asInput, has, optionalBoolean, optionalString, rejectUnknown, requireArray, requireString } from "../validation/fields.ts";
import type { Input } from "../validation/fields.ts";
import type { Deps } from "../deps.ts";
import type { Store } from "../store/store.ts";
import { wantsEvent } from "./webhook.ts";
import type { DeliveryStatus, WebhookDelivery, WebhookEndpoint } from "./webhook.ts";

export interface NewEndpoint {
  url: string;
  description: string | null;
  events: EventType[];
}

export type EndpointChanges = Partial<NewEndpoint> & { active?: boolean };

/**
 * Endpoint URLs must be https, except on loopback addresses, where plain http is allowed for local
 * development against `ledger serve`.
 */
function readUrl(input: Input): string {
  const text = requireString(input, "url", 2000);
  let url: URL;
  try {
    url = new URL(text);
  } catch {
    throw new ValidationError("url must be an absolute URL", "url");
  }
  const local = url.hostname === "localhost" || url.hostname === "127.0.0.1" || url.hostname === "[::1]";
  if (url.protocol !== "https:" && !(url.protocol === "http:" && local)) {
    throw new ValidationError("url must use https", "url");
  }
  if (url.username !== "" || url.password !== "") throw new ValidationError("url must not contain credentials", "url");
  return url.toString();
}

function readEvents(input: Input): EventType[] {
  const events = requireArray(input, "events", EVENT_TYPES.length).map((value, index) => {
    if (typeof value !== "string" || !isEventType(value)) {
      throw new ValidationError(`events[${index}] must be one of ${EVENT_TYPES.join(", ")}`, `events[${index}]`);
    }
    return value;
  });
  return [...new Set(events)];
}

export function parseNewEndpoint(body: unknown): NewEndpoint {
  const input = asInput(body);
  rejectUnknown(input, ["url", "description", "events"]);
  return {
    url: readUrl(input),
    description: optionalString(input, "description", 200) ?? null,
    events: has(input, "events") ? readEvents(input) : [],
  };
}

export function parseEndpointChanges(body: unknown): EndpointChanges {
  const input = asInput(body);
  rejectUnknown(input, ["url", "description", "events", "active"]);
  const changes: EndpointChanges = {};
  if (has(input, "url")) changes.url = readUrl(input);
  const description = optionalString(input, "description", 200);
  if (description !== undefined) changes.description = description;
  if (has(input, "events")) changes.events = readEvents(input);
  const active = optionalBoolean(input, "active");
  if (active !== undefined) changes.active = active;
  return changes;
}

export function newSecret(): string {
  return `whsec_${randomBytes(24).toString("base64url")}`;
}

/** Queues a delivery of the event to every active endpoint that wants it. EventLog calls it as it records. */
export function enqueueDeliveries(deps: Pick<Deps, "store" | "ids">, event: LedgerEvent): WebhookDelivery[] {
  const deliveries: WebhookDelivery[] = [];
  for (const endpoint of deps.store.webhookEndpoints.all()) {
    if (!wantsEvent(endpoint, event.type)) continue;
    const delivery: WebhookDelivery = {
      id: deps.ids.next("whd"),
      endpoint_id: endpoint.id,
      event_id: event.id,
      event_type: event.type,
      status: "pending",
      attempts: 0,
      next_attempt_at: event.created_at,
      last_attempt_at: null,
      last_status: null,
      last_error: null,
      created_at: event.created_at,
    };
    deps.store.webhookDeliveries.insert(delivery);
    deliveries.push(delivery);
  }
  return deliveries;
}

/**
 * An endpoint that answered 410 Gone: it is disabled, and every delivery still pending for it fails without
 * being sent. It gets new events again once it is turned back on (`active: true`).
 */
export function endpointGone(deps: Pick<Deps, "store">, endpointId: string): void {
  const endpoint = deps.store.webhookEndpoints.get(endpointId);
  if (!endpoint) return;
  deps.store.webhookEndpoints.update({ ...endpoint, active: false });
  for (const delivery of deps.store.webhookDeliveries.all()) {
    if (delivery.endpoint_id === endpointId && delivery.status === "pending") {
      deps.store.webhookDeliveries.update({ ...delivery, status: "failed", next_attempt_at: null, last_error: "endpoint gone" });
    }
  }
}

export interface DeliveryFilter {
  endpointId?: string;
  status?: DeliveryStatus;
}

export class WebhookService {
  readonly #deps: Deps;

  constructor(deps: Deps) {
    this.#deps = deps;
  }

  get #store(): Store {
    return this.#deps.store;
  }

  create(input: NewEndpoint): WebhookEndpoint {
    const endpoint: WebhookEndpoint = {
      id: this.#deps.ids.next("we"),
      ...input,
      secret: newSecret(),
      active: true,
      created_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.#store.webhookEndpoints.insert(endpoint);
    return endpoint;
  }

  get(id: string): WebhookEndpoint {
    const endpoint = this.#store.webhookEndpoints.get(id);
    if (!endpoint) throw new NotFoundError("webhook endpoint", id);
    return endpoint;
  }

  list(): WebhookEndpoint[] {
    return this.#store.webhookEndpoints.all().sort(newestFirst);
  }

  update(id: string, changes: EndpointChanges): WebhookEndpoint {
    const endpoint = { ...this.get(id), ...changes };
    this.#store.webhookEndpoints.update(endpoint);
    return endpoint;
  }

  /** A new secret for the endpoint. The old one stops working at once. */
  rollSecret(id: string): WebhookEndpoint {
    const endpoint = { ...this.get(id), secret: newSecret() };
    this.#store.webhookEndpoints.update(endpoint);
    return endpoint;
  }

  /** Deletes the endpoint. Deliveries still pending for it are dropped; the others are kept for the record. */
  delete(id: string): void {
    this.get(id);
    for (const delivery of this.#store.webhookDeliveries.all()) {
      if (delivery.endpoint_id === id && delivery.status === "pending") this.#store.webhookDeliveries.delete(delivery.id);
    }
    this.#store.webhookEndpoints.delete(id);
  }

  deliveries(filter: DeliveryFilter, page: PageRequest): PageResult<WebhookDelivery> {
    const matching = this.#store.webhookDeliveries
      .all()
      .filter((delivery) => filter.endpointId === undefined || delivery.endpoint_id === filter.endpointId)
      .filter((delivery) => filter.status === undefined || delivery.status === filter.status)
      .sort(newestFirst);
    return paginate(matching, page);
  }

  delivery(id: string): WebhookDelivery {
    const delivery = this.#store.webhookDeliveries.get(id);
    if (!delivery) throw new NotFoundError("webhook delivery", id);
    return delivery;
  }

  /** Queues a failed or succeeded delivery to be sent again at the next run, with a fresh set of retries. */
  redeliver(id: string): WebhookDelivery {
    const delivery: WebhookDelivery = {
      ...this.delivery(id),
      status: "pending",
      attempts: 0,
      next_attempt_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.#store.webhookDeliveries.update(delivery);
    return delivery;
  }
}
