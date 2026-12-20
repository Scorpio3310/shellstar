import { ValidationError } from "../../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../../util/dates.ts";
import type { Deps } from "../../deps.ts";
import type { PageRequest, PageResult } from "../../store/page.ts";
import { ReportSubscriptionRepository } from "../../store/report-subscriptions-repo.ts";
import { renderReport } from "../output/formats.ts";
import { describeRun } from "../output/text-writer.ts";
import type { SavedReportService } from "../saved/service.ts";
import type { ReportDelivery } from "./delivery.ts";
import { firstRunOn, nextRunAfter } from "./subscription.ts";
import type { ReportSubscription } from "./subscription.ts";
import type { SubscriptionInput } from "./validation.ts";

/** Saved reports sent on a schedule, and the deliveries they make. */
export class SubscriptionService {
  readonly repo: ReportSubscriptionRepository;
  readonly #deps: Deps;
  readonly #saved: SavedReportService;

  constructor(deps: Deps, saved: SavedReportService) {
    this.#deps = deps;
    this.#saved = saved;
    this.repo = new ReportSubscriptionRepository(deps.store);
  }

  #today(): string {
    return toIsoDate(this.#deps.clock.now());
  }

  #savedExists(id: string): void {
    if (!this.#saved.repo.find(id)) throw new ValidationError(`No such saved report: ${id}`, "saved_report");
  }

  create(input: SubscriptionInput): ReportSubscription {
    this.#savedExists(input.saved_report_id);
    const now = toIsoInstant(this.#deps.clock.now());
    const subscription: ReportSubscription = {
      id: this.#deps.ids.next("rsub"),
      ...input,
      next_run_on: firstRunOn(input, this.#today()),
      last_run_on: null,
      created_at: now,
      updated_at: now,
    };
    this.repo.insert(subscription);
    return subscription;
  }

  get(id: string): ReportSubscription {
    return this.repo.require(id);
  }

  list(filter: { savedReport?: string }, page: PageRequest): PageResult<ReportSubscription> {
    return this.repo.list(filter, page);
  }

  inputOf(subscription: ReportSubscription): SubscriptionInput {
    const { saved_report_id, recipients, frequency, weekday, month_day, format, active } = subscription;
    return { saved_report_id, recipients, frequency, weekday, month_day, format, active };
  }

  /** A change of schedule, or turning it back on, counts from today: runs missed while it was off are not made. */
  update(id: string, input: SubscriptionInput): ReportSubscription {
    const existing = this.repo.require(id);
    const rescheduled =
      input.frequency !== existing.frequency || input.weekday !== existing.weekday || input.month_day !== existing.month_day || (input.active && !existing.active);
    const updated: ReportSubscription = {
      ...existing,
      ...input,
      next_run_on: rescheduled ? firstRunOn(input, this.#today()) : existing.next_run_on,
      updated_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.repo.update(updated);
    return updated;
  }

  delete(id: string): void {
    this.repo.require(id);
    this.repo.delete(id);
  }

  /**
   * Makes the deliveries of every active subscription due today or before, one per recipient, and moves
   * each on to its next run. A subscription whose saved report was deleted is turned off instead.
   */
  deliverDue(): ReportDelivery[] {
    const today = this.#today();
    const now = toIsoInstant(this.#deps.clock.now());
    const made: ReportDelivery[] = [];
    for (const subscription of this.repo.due(today)) {
      if (!this.#saved.repo.find(subscription.saved_report_id)) {
        this.repo.update({ ...subscription, active: false, updated_at: now });
        continue;
      }
      const { saved, table } = this.#saved.run(subscription.saved_report_id);
      const rendered = renderReport(table, subscription.format);
      const subject = `${saved.name}: ${table.definition.title}, ${describeRun(table)}`;
      for (const to of subscription.recipients) {
        const delivery: ReportDelivery = {
          id: this.#deps.ids.next("rdl"),
          subscription_id: subscription.id,
          saved_report_id: saved.id,
          report: saved.report,
          to,
          subject,
          content_type: rendered.contentType,
          file_name: rendered.fileName,
          body: rendered.body,
          created_at: now,
        };
        this.repo.insertDelivery(delivery);
        made.push(delivery);
      }
      this.repo.update({ ...subscription, last_run_on: today, next_run_on: nextRunAfter(subscription, today), updated_at: now });
    }
    return made;
  }

  deliveries(filter: { subscription?: string }, page: PageRequest): PageResult<ReportDelivery> {
    return this.repo.deliveries(filter, page);
  }

  delivery(id: string): ReportDelivery {
    return this.repo.requireDelivery(id);
  }
}
