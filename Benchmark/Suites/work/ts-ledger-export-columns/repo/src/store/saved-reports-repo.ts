import { NotFoundError } from "../util/errors.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { SavedReport } from "../reports/saved/saved-report.ts";

export class SavedReportRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(id: string): SavedReport | undefined {
    return this.#store.savedReports.get(id);
  }

  require(id: string): SavedReport {
    const found = this.find(id);
    if (!found) throw new NotFoundError("saved report", id);
    return found;
  }

  findByName(name: string): SavedReport | undefined {
    const wanted = name.toLowerCase();
    return this.#store.savedReports.all().find((saved) => saved.name.toLowerCase() === wanted);
  }

  list(filter: { report?: string }, page: PageRequest): PageResult<SavedReport> {
    const matching = this.#store.savedReports
      .all()
      .filter((saved) => filter.report === undefined || saved.report === filter.report)
      .sort(newestFirst);
    return paginate(matching, page);
  }

  /** Saved reports for a customer: when a customer is archived, these stop making sense. */
  forCustomer(customerId: string): SavedReport[] {
    return this.#store.savedReports.all().filter((saved) => saved.customer_id === customerId);
  }

  insert(saved: SavedReport): void {
    this.#store.savedReports.insert(saved);
  }

  update(saved: SavedReport): void {
    this.#store.savedReports.update(saved);
  }

  delete(id: string): boolean {
    return this.#store.savedReports.delete(id);
  }
}
