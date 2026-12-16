import { NotFoundError } from "../util/errors.ts";
import { inRange } from "../util/dates.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { Invoice, InvoiceStatus } from "../invoices/invoice.ts";

export interface InvoiceFilter {
  status?: InvoiceStatus;
  customerId?: string;
  /** Issue dates, both ends included. Drafts have no issue date and never match a date range. */
  issuedFrom?: string;
  issuedTo?: string;
  /** Any other test an invoice must pass, such as a search query. */
  where?: (invoice: Invoice) => boolean;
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
      .filter((invoice) => filter.where === undefined || filter.where(invoice))
      .sort(newestFirst);
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return paginate(this.matching(filter), page);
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
