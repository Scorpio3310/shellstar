import { ConflictError } from "../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../util/dates.ts";
import { isPositive, isZero, toDecimalString } from "../money/money.ts";
import { CustomerRepository } from "../store/customers-repo.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import { PaymentRepository } from "../store/payments-repo.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import { nextInvoiceNumber } from "./numbering.ts";
import { dueOn } from "./due-dates.ts";
import { assertMove } from "./lifecycle.ts";
import { InvoiceReader } from "./reader.ts";
import type { Invoice } from "./invoice.ts";

/** An invoice's life after its draft: issuing it, voiding it, writing it off, and marking it paid. */
export class InvoiceIssuing {
  readonly #deps: Deps;
  readonly #repo: InvoiceRepository;
  readonly #reader: InvoiceReader;
  readonly #customers: CustomerRepository;
  readonly #payments: PaymentRepository;
  readonly #events: EventLog;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.#repo = new InvoiceRepository(deps.store);
    this.#reader = new InvoiceReader(deps);
    this.#customers = new CustomerRepository(deps.store);
    this.#payments = new PaymentRepository(deps.store);
    this.#events = new EventLog(deps);
  }

  #now(): string {
    return toIsoInstant(this.#deps.clock.now());
  }

  /**
   * Issues a draft: it gets the next number of the year, today's date and a due date from the customer's
   * terms, and can no longer change. An invoice that comes to nothing is paid at once.
   */
  finalize(id: string): Invoice {
    const invoice = this.#repo.require(id);
    assertMove(invoice, "open");
    if (invoice.lines.length === 0) throw new ConflictError("no_lines", "An invoice needs at least one line to be finalized");
    const customer = this.#customers.require(invoice.customer_id);
    const now = this.#deps.clock.now();
    const issuedOn = toIsoDate(now);
    const finalized: Invoice = {
      ...invoice,
      status: "open",
      number: nextInvoiceNumber(this.#deps.store.sequences, now.getUTCFullYear()),
      issued_on: issuedOn,
      due_on: dueOn(issuedOn, customer.payment_terms_days),
    };
    const totals = this.#reader.totalsFor(finalized);
    if (!isPositive(totals.due)) {
      finalized.status = "paid";
      finalized.paid_at = toIsoInstant(now);
    }
    this.#repo.update(finalized);
    this.#events.record("invoice.finalized", id, { number: finalized.number, total: toDecimalString(totals.total), currency: finalized.currency });
    if (finalized.status === "paid") this.#events.record("invoice.paid", id, { number: finalized.number });
    return finalized;
  }

  void(id: string): Invoice {
    const invoice = this.#repo.require(id);
    assertMove(invoice, "void");
    if (this.#payments.forInvoice(id).length > 0) {
      throw new ConflictError("has_payments", "An invoice with payments cannot be voided; issue a credit note instead");
    }
    const voided = { ...invoice, status: "void" as const, voided_at: this.#now() };
    this.#repo.update(voided);
    this.#events.record("invoice.voided", id, { number: invoice.number });
    return voided;
  }

  markUncollectible(id: string): Invoice {
    const invoice = this.#repo.require(id);
    assertMove(invoice, "uncollectible");
    const marked = { ...invoice, status: "uncollectible" as const, marked_uncollectible_at: this.#now() };
    this.#repo.update(marked);
    this.#events.record("invoice.marked_uncollectible", id, { number: invoice.number });
    return marked;
  }

  /** After a payment or a credit note: an invoice with nothing left to pay is paid. */
  settle(id: string): Invoice {
    const invoice = this.#repo.require(id);
    if (invoice.status !== "open" && invoice.status !== "uncollectible") return invoice;
    if (!isZero(this.#reader.totalsFor(invoice).due)) return invoice;
    const paid = { ...invoice, status: "paid" as const, paid_at: this.#now() };
    this.#repo.update(paid);
    this.#events.record("invoice.paid", id, { number: invoice.number });
    return paid;
  }
}
