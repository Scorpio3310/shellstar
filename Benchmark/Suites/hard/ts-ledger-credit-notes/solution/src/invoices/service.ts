import { ConflictError, ValidationError } from "../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../util/dates.ts";
import { isPositive, isZero, toDecimalString } from "../money/money.ts";
import { CustomerRepository } from "../store/customers-repo.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { InvoiceFilter } from "../store/invoices-repo.ts";
import { PaymentRepository } from "../store/payments-repo.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import { CreditNoteRepository } from "../store/credit-notes-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import type { Customer } from "../customers/customer.ts";
import type { Payment } from "../payments/payment.ts";
import { isIssued } from "../credit-notes/credit-note.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import { computeTotals } from "./totals.ts";
import type { InvoiceTotals } from "./totals.ts";
import { nextInvoiceNumber } from "./numbering.ts";
import { dueOn } from "./due-dates.ts";
import { assertDraft, assertMove } from "./lifecycle.ts";
import type { Invoice, LineItem } from "./invoice.ts";
import type { InvoiceChanges, NewInvoice, NewLine } from "./validation.ts";

/**
 * An invoice with everything needed to show it: its customer, its amounts, and what was paid and credited.
 * `creditNotes` has the void ones too, which the totals leave out, for reports as of a day before the void.
 */
export interface InvoiceDetails {
  invoice: Invoice;
  customer: Customer;
  totals: InvoiceTotals;
  payments: Payment[];
  creditNotes: CreditNote[];
}

export class InvoiceService {
  readonly #deps: Deps;
  readonly repo: InvoiceRepository;
  readonly #customers: CustomerRepository;
  readonly #payments: PaymentRepository;
  readonly #taxRates: TaxRateRepository;
  readonly #creditNotes: CreditNoteRepository;
  readonly #events: EventLog;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.#events = new EventLog(deps);
    this.repo = new InvoiceRepository(deps.store);
    this.#customers = new CustomerRepository(deps.store);
    this.#payments = new PaymentRepository(deps.store);
    this.#taxRates = new TaxRateRepository(deps.store);
    this.#creditNotes = new CreditNoteRepository(deps.store);
  }

  #now(): string {
    return toIsoInstant(this.#deps.clock.now());
  }

  /** Lines as stored: products looked up, tax rates checked. */
  #lines(lines: readonly NewLine[], currency: string, offset = 0): LineItem[] {
    return lines.map((line, position) => {
      const index = offset + position;
      let { description, unit_price: unitPrice, tax_rate_id: taxRateId } = line;
      const productId = line.product_id ?? null;
      if (productId !== null) {
        const product = this.#deps.store.products.get(productId);
        if (!product) throw new ValidationError(`No such product: ${productId}`, `lines[${index}].product`);
        if (!product.active) throw new ValidationError(`Product ${productId} is no longer sold`, `lines[${index}].product`);
        const price = product.prices[currency];
        if (unitPrice === null && price === undefined) {
          throw new ValidationError(`Product ${productId} has no price in ${currency}`, `lines[${index}].product`);
        }
        description ??= product.name;
        unitPrice ??= price ?? null;
        taxRateId ??= product.tax_rate_id;
      }
      if (description === null || unitPrice === null) throw new ValidationError("A line needs a description and a unit price, or a product", `lines[${index}]`);
      if (taxRateId !== null) {
        const rate = this.#taxRates.find(taxRateId);
        if (!rate) throw new ValidationError(`No such tax rate: ${taxRateId}`, `lines[${index}].tax_rate`);
        if (!rate.active) throw new ValidationError(`Tax rate ${rate.id} is no longer in use`, `lines[${index}].tax_rate`);
      }
      return {
        id: this.#deps.ids.next("li"),
        description,
        quantity: line.quantity,
        unit_price: unitPrice,
        tax_rate_id: taxRateId,
        product_id: productId,
      };
    });
  }

  create(input: NewInvoice): Invoice {
    const customer = this.#customers.find(input.customer_id);
    if (!customer) throw new ValidationError(`No such customer: ${input.customer_id}`, "customer");
    if (customer.archived_at !== null) {
      throw new ConflictError("customer_archived", `Customer ${customer.id} is archived and gets no new invoices`);
    }
    const invoice: Invoice = {
      id: this.#deps.ids.next("inv"),
      number: null,
      customer_id: customer.id,
      currency: customer.currency,
      status: "draft",
      lines: this.#lines(input.lines, customer.currency),
      memo: input.memo,
      po_number: input.po_number,
      created_at: this.#now(),
      issued_on: null,
      due_on: null,
      paid_at: null,
      voided_at: null,
      marked_uncollectible_at: null,
    };
    this.repo.insert(invoice);
    this.#events.record("invoice.created", invoice.id, { customer: invoice.customer_id });
    return invoice;
  }

  get(id: string): Invoice {
    return this.repo.require(id);
  }

  totalsFor(invoice: Invoice): InvoiceTotals {
    const customer = this.#customers.require(invoice.customer_id);
    return computeTotals({
      invoice,
      taxRates: this.#taxRates.byId(),
      taxExempt: customer.tax_exempt,
      payments: this.#payments.forInvoice(invoice.id),
      creditNotes: this.#creditNotes.forInvoice(invoice.id).filter(isIssued),
    });
  }

  details(id: string): InvoiceDetails {
    const invoice = this.repo.require(id);
    return {
      invoice,
      customer: this.#customers.require(invoice.customer_id),
      totals: this.totalsFor(invoice),
      payments: this.#payments.forInvoice(id),
      creditNotes: this.#creditNotes.forInvoice(id),
    };
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return this.repo.list(filter, page);
  }

  update(id: string, changes: InvoiceChanges): Invoice {
    const invoice = this.repo.require(id);
    assertDraft(invoice);
    const updated: Invoice = { ...invoice };
    if (changes.memo !== undefined) updated.memo = changes.memo;
    if (changes.po_number !== undefined) updated.po_number = changes.po_number;
    if (changes.lines !== undefined) updated.lines = this.#lines(changes.lines, invoice.currency);
    this.repo.update(updated);
    return updated;
  }

  /** A new draft with the same customer, lines and memo. Prices are copied as they are, not looked up again. */
  duplicate(id: string): Invoice {
    const source = this.repo.require(id);
    const copy = this.create({
      customer_id: source.customer_id,
      lines: source.lines.map(({ description, quantity, unit_price, tax_rate_id }) => ({ description, quantity, unit_price, tax_rate_id })),
      memo: source.memo,
      po_number: null,
    });
    const lines = copy.lines.map((line, index) => ({ ...line, product_id: source.lines[index].product_id ?? null }));
    const updated = { ...copy, lines };
    this.repo.update(updated);
    return updated;
  }

  addLine(id: string, line: NewLine): Invoice {
    const invoice = this.repo.require(id);
    assertDraft(invoice);
    if (invoice.lines.length >= 200) throw new ValidationError("An invoice has at most 200 lines", "lines");
    const updated = { ...invoice, lines: [...invoice.lines, ...this.#lines([line], invoice.currency, invoice.lines.length)] };
    this.repo.update(updated);
    return updated;
  }

  removeLine(id: string, lineId: string): Invoice {
    const invoice = this.repo.require(id);
    assertDraft(invoice);
    const lines = invoice.lines.filter((line) => line.id !== lineId);
    if (lines.length === invoice.lines.length) throw new ValidationError(`No such line: ${lineId}`, "line");
    const updated = { ...invoice, lines };
    this.repo.update(updated);
    return updated;
  }

  deleteDraft(id: string): void {
    assertDraft(this.repo.require(id));
    this.repo.delete(id);
  }

  /**
   * Issues a draft: it gets the next number of the year, today's date and a due date from the customer's
   * terms, and can no longer change. An invoice that comes to nothing is paid at once.
   */
  finalize(id: string): Invoice {
    const invoice = this.repo.require(id);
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
    const totals = this.totalsFor(finalized);
    if (!isPositive(totals.due)) {
      finalized.status = "paid";
      finalized.paid_at = toIsoInstant(now);
    }
    this.repo.update(finalized);
    this.#events.record("invoice.finalized", id, { number: finalized.number, total: toDecimalString(totals.total), currency: finalized.currency });
    if (finalized.status === "paid") this.#events.record("invoice.paid", id, { number: finalized.number });
    return finalized;
  }

  void(id: string): Invoice {
    const invoice = this.repo.require(id);
    assertMove(invoice, "void");
    if (this.#payments.forInvoice(id).length > 0) {
      throw new ConflictError("has_payments", "An invoice with payments cannot be voided; issue a credit note instead");
    }
    const voided = { ...invoice, status: "void" as const, voided_at: this.#now() };
    this.repo.update(voided);
    this.#events.record("invoice.voided", id, { number: invoice.number });
    return voided;
  }

  markUncollectible(id: string): Invoice {
    const invoice = this.repo.require(id);
    assertMove(invoice, "uncollectible");
    const marked = { ...invoice, status: "uncollectible" as const, marked_uncollectible_at: this.#now() };
    this.repo.update(marked);
    this.#events.record("invoice.marked_uncollectible", id, { number: invoice.number });
    return marked;
  }

  /**
   * After a credit note is voided: a paid invoice with something to pay again is owed again, uncollectible
   * if it had been written off, else open. This is the one way back from paid.
   */
  reopen(id: string): Invoice {
    const invoice = this.repo.require(id);
    if (invoice.status !== "paid" || !isPositive(this.totalsFor(invoice).due)) return invoice;
    const status = invoice.marked_uncollectible_at !== null ? ("uncollectible" as const) : ("open" as const);
    const reopened = { ...invoice, status, paid_at: null };
    this.repo.update(reopened);
    return reopened;
  }

  /** After a payment or a credit note: an invoice with nothing left to pay is paid. */
  settle(id: string): Invoice {
    const invoice = this.repo.require(id);
    if (invoice.status !== "open" && invoice.status !== "uncollectible") return invoice;
    if (!isZero(this.totalsFor(invoice).due)) return invoice;
    const paid = { ...invoice, status: "paid" as const, paid_at: this.#now() };
    this.repo.update(paid);
    this.#events.record("invoice.paid", id, { number: invoice.number });
    return paid;
  }
}
