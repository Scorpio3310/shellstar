import { NotFoundError } from "../util/errors.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { ReportSubscription } from "../reports/subscriptions/subscription.ts";
import type { ReportDelivery } from "../reports/subscriptions/delivery.ts";

export class ReportSubscriptionRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(id: string): ReportSubscription | undefined {
    return this.#store.reportSubscriptions.get(id);
  }

  require(id: string): ReportSubscription {
    const found = this.find(id);
    if (!found) throw new NotFoundError("report subscription", id);
    return found;
  }

  list(filter: { savedReport?: string }, page: PageRequest): PageResult<ReportSubscription> {
    const matching = this.#store.reportSubscriptions
      .all()
      .filter((subscription) => filter.savedReport === undefined || subscription.saved_report_id === filter.savedReport)
      .sort(newestFirst);
    return paginate(matching, page);
  }

  /** Active subscriptions due on or before `today`, the longest waiting first. */
  due(today: string): ReportSubscription[] {
    return this.#store.reportSubscriptions
      .all()
      .filter((subscription) => subscription.active && subscription.next_run_on <= today)
      .sort((a, b) => (a.next_run_on < b.next_run_on ? -1 : a.next_run_on > b.next_run_on ? 1 : a.id < b.id ? -1 : 1));
  }

  insert(subscription: ReportSubscription): void {
    this.#store.reportSubscriptions.insert(subscription);
  }

  update(subscription: ReportSubscription): void {
    this.#store.reportSubscriptions.update(subscription);
  }

  delete(id: string): boolean {
    return this.#store.reportSubscriptions.delete(id);
  }

  insertDelivery(delivery: ReportDelivery): void {
    this.#store.reportDeliveries.insert(delivery);
  }

  requireDelivery(id: string): ReportDelivery {
    const found = this.#store.reportDeliveries.get(id);
    if (!found) throw new NotFoundError("report delivery", id);
    return found;
  }

  deliveries(filter: { subscription?: string }, page: PageRequest): PageResult<ReportDelivery> {
    const matching = this.#store.reportDeliveries
      .all()
      .filter((delivery) => filter.subscription === undefined || delivery.subscription_id === filter.subscription)
      .sort(newestFirst);
    return paginate(matching, page);
  }
}
