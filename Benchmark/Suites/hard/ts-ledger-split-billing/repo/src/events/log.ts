import { toIsoInstant } from "../util/dates.ts";
import { newestFirst, paginate } from "../store/page.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import type { EventType, LedgerEvent } from "./event.ts";
import { enqueueDeliveries } from "../webhooks/service.ts";

export interface EventFilter {
  type?: EventType;
  subject?: string;
}

export class EventLog {
  readonly #deps: Deps;

  constructor(deps: Deps) {
    this.#deps = deps;
  }

  record(type: EventType, subject: string, data: Record<string, unknown> = {}): LedgerEvent {
    const event: LedgerEvent = {
      id: this.#deps.ids.next("evt"),
      type,
      subject,
      data,
      created_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.#deps.store.events.insert(event);
    enqueueDeliveries(this.#deps, event);
    return event;
  }

  list(filter: EventFilter, page: PageRequest): PageResult<LedgerEvent> {
    const matching = this.#deps.store.events
      .all()
      .filter((event) => filter.type === undefined || event.type === filter.type)
      .filter((event) => filter.subject === undefined || event.subject === filter.subject)
      .sort(newestFirst);
    return paginate(matching, page);
  }
}
