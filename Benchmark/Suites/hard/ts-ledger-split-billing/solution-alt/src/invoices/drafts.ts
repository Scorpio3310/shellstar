import { ConflictError, ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import { assertDraft } from "./lifecycle.ts";
import { priceLines } from "./pricing.ts";
import type { Invoice } from "./invoice.ts";
import type { InvoiceChanges, NewInvoice, NewLine } from "./validation.ts";

const MAX_LINES = 200;

/** The draft side of invoices: everything that may happen to an invoice before it is finalized. */
export class InvoiceDrafts {
  readonly #deps: Deps;
  readonly #invoices: InvoiceRepository;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.#invoices = new InvoiceRepository(deps.store);
  }

  /** The draft, or a ConflictError when the invoice is no longer one. */
  #draft(id: string): Invoice {
    const invoice = this.#invoices.require(id);
    assertDraft(invoice);
    return invoice;
  }

  #save(invoice: Invoice): Invoice {
    this.#invoices.update(invoice);
    return invoice;
  }

  create(input: NewInvoice): Invoice {
    const customer = this.#deps.store.customers.get(input.customer_id);
    if (customer === undefined) throw new ValidationError(`No such customer: ${input.customer_id}`, "customer");
    if (customer.archived_at !== null) {
      throw new ConflictError("customer_archived", `Customer ${customer.id} is archived and gets no new invoices`);
    }
    const id = this.#deps.ids.next("inv");
    const lines = priceLines(this.#deps, input.lines, customer.currency);
    const invoice: Invoice = {
      id,
      number: null,
      customer_id: customer.id,
      currency: customer.currency,
      status: "draft",
      lines,
      memo: input.memo,
      po_number: input.po_number,
      created_at: toIsoInstant(this.#deps.clock.now()),
      issued_on: null,
      due_on: null,
      paid_at: null,
      voided_at: null,
      marked_uncollectible_at: null,
    };
    this.#invoices.insert(invoice);
    new EventLog(this.#deps).record("invoice.created", invoice.id, { customer: invoice.customer_id });
    return invoice;
  }

  update(id: string, changes: InvoiceChanges): Invoice {
    const invoice = this.#draft(id);
    return this.#save({
      ...invoice,
      memo: changes.memo !== undefined ? changes.memo : invoice.memo,
      po_number: changes.po_number !== undefined ? changes.po_number : invoice.po_number,
      lines: changes.lines !== undefined ? priceLines(this.#deps, changes.lines, invoice.currency) : invoice.lines,
    });
  }

  /** A new draft for the same customer with the same lines and memo; prices are copied, not looked up again. */
  duplicate(id: string): Invoice {
    const source = this.#invoices.require(id);
    const copy = this.create({
      customer_id: source.customer_id,
      lines: source.lines.map((line) => ({ description: line.description, quantity: line.quantity, unit_price: line.unit_price, tax_rate_id: line.tax_rate_id })),
      memo: source.memo,
      po_number: null,
    });
    copy.lines.forEach((line, index) => {
      line.product_id = source.lines[index].product_id ?? null;
    });
    return this.#save(copy);
  }

  addLine(id: string, line: NewLine): Invoice {
    const invoice = this.#draft(id);
    if (invoice.lines.length >= MAX_LINES) throw new ValidationError(`An invoice has at most ${MAX_LINES} lines`, "lines");
    const added = priceLines(this.#deps, [line], invoice.currency, invoice.lines.length);
    return this.#save({ ...invoice, lines: invoice.lines.concat(added) });
  }

  removeLine(id: string, lineId: string): Invoice {
    const invoice = this.#draft(id);
    if (!invoice.lines.some((line) => line.id === lineId)) throw new ValidationError(`No such line: ${lineId}`, "line");
    return this.#save({ ...invoice, lines: invoice.lines.filter((line) => line.id !== lineId) });
  }

  deleteDraft(id: string): void {
    this.#draft(id);
    this.#invoices.delete(id);
  }
}
