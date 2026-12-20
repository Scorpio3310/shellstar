import type { Store } from "./store.ts";
import type { ColumnPreference, LayoutScope } from "../preferences/preference.ts";
import { sameScope } from "../preferences/preference.ts";

/** Column layouts by report and scope. There is at most one per report for the account and one per customer. */
export class PreferenceRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(report: string, scope: LayoutScope): ColumnPreference | undefined {
    return this.#store.columnPreferences.all().find((preference) => preference.report === report && sameScope(preference, scope));
  }

  /** Every layout of a report: the account's first, then customers' in the order they were made. */
  forReport(report: string): ColumnPreference[] {
    return this.#store.columnPreferences
      .all()
      .filter((preference) => preference.report === report)
      .sort((a, b) => (a.customer_id === null ? -1 : b.customer_id === null ? 1 : a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0));
  }

  /** Every layout a customer has, for any report. */
  forCustomer(customerId: string): ColumnPreference[] {
    return this.#store.columnPreferences.all().filter((preference) => preference.customer_id === customerId);
  }

  insert(preference: ColumnPreference): void {
    this.#store.columnPreferences.insert(preference);
  }

  update(preference: ColumnPreference): void {
    this.#store.columnPreferences.update(preference);
  }

  delete(id: string): boolean {
    return this.#store.columnPreferences.delete(id);
  }
}
