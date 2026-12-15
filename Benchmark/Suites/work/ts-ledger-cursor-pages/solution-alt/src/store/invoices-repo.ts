import { NotFoundError } from "../util/errors.ts";
import { inRange } from "../util/dates.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { Invoice, InvoiceStatus } from "../invoices/invoice.ts";

/** Where a page of invoices ended. */
export interface InvoiceKey {
  created_at: string;
  id: string;
}

export interface InvoiceFilter {
  status?: InvoiceStatus;
  customerId?: string;
  /** Issue dates, both ends included. Drafts have no issue date and never match a date range. */
  issuedFrom?: string;
  issuedTo?: string;
}

export class InvoiceRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(id: string): Invoice | undefined {
    return this.#store.invoices.get(id);
  }

  require(id: string): Invoice {
    const invoice = this.find(id);
    if (!invoice) throw new NotFoundError("invoice", id);
    return invoice;
  }

  findByNumber(number: string): Invoice | undefined {
    return this.#store.invoices.all().find((invoice) => invoice.number === number);
  }

  /** Every invoice that matches, newest first. */
  matching(filter: InvoiceFilter): Invoice[] {
    const dated = filter.issuedFrom !== undefined || filter.issuedTo !== undefined;
    return this.#store.invoices
      .all()
      .filter((invoice) => filter.status === undefined || invoice.status === filter.status)
      .filter((invoice) => filter.customerId === undefined || invoice.customer_id === filter.customerId)
      .filter((invoice) => {
        if (!dated) return true;
        if (invoice.issued_on === null) return false;
        return inRange(invoice.issued_on, filter.issuedFrom ?? null, filter.issuedTo ?? null);
      })
      .sort(newestFirst);
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return paginate(this.matching(filter), page);
  }

  /**
   * Keyset paging: up to `limit` matching invoices that come after `after` in the list's order (newest
   * first, then larger id first), and whether any are left after them. A key is a position, not a
   * count, so invoices added or deleted meanwhile do not move it.
   */
  after(filter: InvoiceFilter, after: InvoiceKey | null, limit: number): { items: Invoice[]; more: boolean } {
    const items: Invoice[] = [];
    for (const invoice of this.matching(filter)) {
      if (after !== null && !(invoice.created_at < after.created_at || (invoice.created_at === after.created_at && invoice.id < after.id))) {
        continue;
      }
      if (items.length === limit) return { items, more: true };
      items.push(invoice);
    }
    return { items, more: false };
  }

  /** Open invoices whose due date is before `asOf`, the longest overdue first. */
  overdue(asOf: string): Invoice[] {
    return this.#store.invoices
      .all()
      .filter((invoice) => invoice.status === "open" && invoice.due_on !== null && invoice.due_on < asOf)
      .sort((a, b) => (a.due_on! < b.due_on! ? -1 : a.due_on! > b.due_on! ? 1 : a.id < b.id ? -1 : 1));
  }

  insert(invoice: Invoice): void {
    this.#store.invoices.insert(invoice);
  }

  update(invoice: Invoice): void {
    this.#store.invoices.update(invoice);
  }

  delete(id: string): boolean {
    return this.#store.invoices.delete(id);
  }
}
