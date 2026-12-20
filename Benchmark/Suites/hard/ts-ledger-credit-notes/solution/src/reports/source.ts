import { dateOf, inRange } from "../util/dates.ts";
import { money, subtract, sum, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import type { Store } from "../store/store.ts";
import type { InvoiceDetails, InvoiceService } from "../invoices/service.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { Customer } from "../customers/customer.ts";
import type { Payment } from "../payments/payment.ts";
import { isIssued } from "../credit-notes/credit-note.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import type { TaxRate } from "../tax/tax-rate.ts";
import type { Product } from "../products/product.ts";
import type { RecurringSchedule } from "../recurring/schedule.ts";
import type { ReportParams } from "./report.ts";

/**
 * An invoice's amounts as they stood at the end of a day: payments received and credit notes issued by then,
 * less the credit notes voided by then.
 */
export interface AmountsOn {
  total: Money;
  paid: Money;
  credited: Money;
  /** Never below zero: an invoice paid twice over owes nothing, it is not owed money. */
  due: Money;
}

/**
 * What report definitions read, and nothing they could change the store with. One source serves one run
 * of one report: invoice details and customers are looked up once and kept, because a report over a year
 * asks for the same customer thousands of times.
 */
export class ReportSource {
  readonly #store: Store;
  readonly #invoices: InvoiceService;
  readonly #details = new Map<string, InvoiceDetails>();
  readonly #customers = new Map<string, Customer>();
  #taxRates: Map<string, TaxRate> | null = null;
  #products: Map<string, Product> | null = null;

  constructor(store: Store, invoices: InvoiceService) {
    this.#store = store;
    this.#invoices = invoices;
  }

  /** Invoices that were issued (not drafts), in the order they were created. */
  issuedInvoices(): Invoice[] {
    return this.#store.invoices.all().filter((invoice) => invoice.status !== "draft" && invoice.issued_on !== null);
  }

  /**
   * Issued invoices a report over a period counts: issued in the period, not void, and matching the
   * customer and currency filters.
   */
  invoicesIssuedIn(params: ReportParams): Invoice[] {
    return this.issuedInvoices()
      .filter((invoice) => invoice.status !== "void")
      .filter((invoice) => inRange(invoice.issued_on!, params.from, params.to))
      .filter((invoice) => this.matches(invoice, params));
  }

  /**
   * Invoices that were owed at the end of `asOf`: issued by then, not void by then, and with something due
   * after the payments and credit notes of that day and before. An invoice paid since, or voided since,
   * still counts: ageing to the end of last month gives the same answer whenever it is run.
   */
  receivables(params: ReportParams): Invoice[] {
    return this.issuedInvoices()
      .filter((invoice) => invoice.issued_on! <= params.asOf)
      .filter((invoice) => !(invoice.status === "void" && invoice.voided_at !== null && dateOf(invoice.voided_at) <= params.asOf))
      .filter((invoice) => this.matches(invoice, params))
      .filter((invoice) => this.amountsOn(invoice.id, params.asOf).due.minor > 0);
  }

  /** Whether an invoice had been written off as uncollectible by the end of `asOf`. */
  writtenOffBy(invoice: Invoice, asOf: string): boolean {
    return invoice.status === "uncollectible" && invoice.marked_uncollectible_at !== null && dateOf(invoice.marked_uncollectible_at) <= asOf;
  }

  /** Whether a credit note had been voided by the end of `asOf`. One voided since still counts, as an invoice does. */
  voidBy(note: CreditNote, asOf: string): boolean {
    return !isIssued(note) && note.voided_at != null && dateOf(note.voided_at) <= asOf;
  }

  amountsOn(invoiceId: string, asOf: string): AmountsOn {
    const details = this.details(invoiceId);
    const currency = details.totals.currency;
    const paid = sum(
      details.payments.filter((payment) => payment.received_on <= asOf).map((payment) => money(payment.amount_minor, payment.currency)),
      currency,
    );
    const credited = sum(
      details.creditNotes
        .filter((note) => dateOf(note.created_at) <= asOf)
        .filter((note) => !this.voidBy(note, asOf))
        .map((note) => money(note.amount_minor, note.currency)),
      currency,
    );
    const due = subtract(subtract(details.totals.total, paid), credited);
    return { total: details.totals.total, paid, credited, due: due.minor > 0 ? due : zero(currency) };
  }

  /** Whether an invoice passes the customer and currency filters. */
  matches(invoice: Invoice, params: ReportParams): boolean {
    if (params.customerId !== null && invoice.customer_id !== params.customerId) return false;
    if (params.currency !== null && invoice.currency !== params.currency) return false;
    return true;
  }

  details(invoiceId: string): InvoiceDetails {
    let found = this.#details.get(invoiceId);
    if (!found) {
      found = this.#invoices.details(invoiceId);
      this.#details.set(invoiceId, found);
    }
    return found;
  }

  customer(id: string): Customer {
    let found = this.#customers.get(id);
    if (!found) {
      const customer = this.#store.customers.get(id);
      if (!customer) throw new Error(`report source: no customer ${id}`);
      found = customer;
      this.#customers.set(id, found);
    }
    return found;
  }

  customers(): Customer[] {
    return this.#store.customers.all();
  }

  invoice(id: string): Invoice {
    const invoice = this.#store.invoices.get(id);
    if (!invoice) throw new Error(`report source: no invoice ${id}`);
    return invoice;
  }

  /** Payments received in the period, oldest first, with the customer and currency filters applied. */
  paymentsReceivedIn(params: ReportParams): Payment[] {
    return this.#store.payments
      .all()
      .filter((payment) => inRange(payment.received_on, params.from, params.to))
      .filter((payment) => this.matches(this.invoice(payment.invoice_id), params))
      .sort((a, b) => (a.received_on < b.received_on ? -1 : a.received_on > b.received_on ? 1 : a.id < b.id ? -1 : 1));
  }

  /** Credit notes issued in the period and not void, oldest first: void ones are left out, as void invoices are. */
  creditNotesIssuedIn(params: ReportParams): CreditNote[] {
    return this.#store.creditNotes
      .all()
      .filter(isIssued)
      .filter((note) => inRange(dateOf(note.created_at), params.from, params.to))
      .filter((note) => this.matches(this.invoice(note.invoice_id), params))
      .sort((a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : a.number < b.number ? -1 : 1));
  }

  /** The latest payment on any of a customer's invoices received on or before `asOf`. */
  lastPaymentOn(customerId: string, asOf: string): string | null {
    let latest: string | null = null;
    for (const payment of this.#store.payments.all()) {
      if (payment.received_on > asOf) continue;
      if (this.invoice(payment.invoice_id).customer_id !== customerId) continue;
      if (latest === null || payment.received_on > latest) latest = payment.received_on;
    }
    return latest;
  }

  /** Recurring schedules that are active, in the order they were made. */
  activeSchedules(): RecurringSchedule[] {
    return this.#store.recurring.all().filter((schedule) => schedule.active);
  }

  taxRate(id: string): TaxRate | undefined {
    this.#taxRates ??= new Map(this.#store.taxRates.all().map((rate) => [rate.id, rate]));
    return this.#taxRates.get(id);
  }

  /** Every product, by the order they were made. */
  products(): Product[] {
    return this.#store.products.all();
  }

  product(id: string): Product | undefined {
    this.#products ??= new Map(this.#store.products.all().map((product) => [product.id, product]));
    return this.#products.get(id);
  }
}

/** Names compared as people sort them, without regard to case; ties fall back to the raw text. */
export function byName(a: string, b: string): number {
  const x = a.toLowerCase();
  const y = b.toLowerCase();
  if (x !== y) return x < y ? -1 : 1;
  return a < b ? -1 : a > b ? 1 : 0;
}
