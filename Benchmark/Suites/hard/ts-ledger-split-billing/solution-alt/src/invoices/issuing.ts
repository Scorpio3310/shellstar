import { ConflictError } from "../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../util/dates.ts";
import { isPositive, isZero, toDecimalString } from "../money/money.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import { nextInvoiceNumber } from "./numbering.ts";
import { dueOn } from "./due-dates.ts";
import { assertMove } from "./lifecycle.ts";
import { InvoiceReader } from "./reader.ts";
import type { Invoice } from "./invoice.ts";

/** Moving an invoice on from draft: open, paid, void, uncollectible. */
export class InvoiceIssuing {
  readonly #deps: Deps;
  readonly #invoices: InvoiceRepository;
  readonly #amounts: InvoiceReader;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.#invoices = new InvoiceRepository(deps.store);
    this.#amounts = new InvoiceReader(deps);
  }

  #record(type: "invoice.finalized" | "invoice.paid" | "invoice.voided" | "invoice.marked_uncollectible", invoice: Invoice, data: Record<string, unknown> = {}): void {
    new EventLog(this.#deps).record(type, invoice.id, { number: invoice.number, ...data });
  }

  #stamp(): string {
    return toIsoInstant(this.#deps.clock.now());
  }

  /** Gives a draft its number, issue date and due date; one that comes to nothing is paid at once. */
  finalize(id: string): Invoice {
    const draft = this.#invoices.require(id);
    assertMove(draft, "open");
    if (draft.lines.length === 0) throw new ConflictError("no_lines", "An invoice needs at least one line to be finalized");
    const terms = this.#deps.store.customers.get(draft.customer_id)!.payment_terms_days;
    const now = this.#deps.clock.now();
    const issuedOn = toIsoDate(now);
    let invoice: Invoice = {
      ...draft,
      status: "open",
      number: nextInvoiceNumber(this.#deps.store.sequences, now.getUTCFullYear()),
      issued_on: issuedOn,
      due_on: dueOn(issuedOn, terms),
    };
    const totals = this.#amounts.totalsFor(invoice);
    const owed = isPositive(totals.due);
    if (!owed) invoice = { ...invoice, status: "paid", paid_at: toIsoInstant(now) };
    this.#invoices.update(invoice);
    this.#record("invoice.finalized", invoice, { total: toDecimalString(totals.total), currency: invoice.currency });
    if (!owed) this.#record("invoice.paid", invoice);
    return invoice;
  }

  void(id: string): Invoice {
    const invoice = this.#invoices.require(id);
    assertMove(invoice, "void");
    if (this.#deps.store.payments.all().some((payment) => payment.invoice_id === id)) {
      throw new ConflictError("has_payments", "An invoice with payments cannot be voided; issue a credit note instead");
    }
    const voided: Invoice = { ...invoice, status: "void", voided_at: this.#stamp() };
    this.#invoices.update(voided);
    this.#record("invoice.voided", invoice);
    return voided;
  }

  markUncollectible(id: string): Invoice {
    const invoice = this.#invoices.require(id);
    assertMove(invoice, "uncollectible");
    const marked: Invoice = { ...invoice, status: "uncollectible", marked_uncollectible_at: this.#stamp() };
    this.#invoices.update(marked);
    this.#record("invoice.marked_uncollectible", invoice);
    return marked;
  }

  /** An open or written-off invoice with nothing left due becomes paid; anything else is left as it is. */
  settle(id: string): Invoice {
    const invoice = this.#invoices.require(id);
    const payable = invoice.status === "open" || invoice.status === "uncollectible";
    if (!payable || !isZero(this.#amounts.totalsFor(invoice).due)) return invoice;
    const paid: Invoice = { ...invoice, status: "paid", paid_at: this.#stamp() };
    this.#invoices.update(paid);
    this.#record("invoice.paid", invoice);
    return paid;
  }
}
