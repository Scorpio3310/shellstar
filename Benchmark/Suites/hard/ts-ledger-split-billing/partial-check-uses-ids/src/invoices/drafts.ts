import { ConflictError, ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { CustomerRepository } from "../store/customers-repo.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import { assertDraft } from "./lifecycle.ts";
import { priceLines } from "./pricing.ts";
import type { Invoice } from "./invoice.ts";
import type { InvoiceChanges, NewInvoice, NewLine } from "./validation.ts";

/** Drafts: making them, changing their lines, memo and PO number, copying and deleting them. */
export class InvoiceDrafts {
  readonly #deps: Deps;
  readonly #repo: InvoiceRepository;
  readonly #customers: CustomerRepository;
  readonly #events: EventLog;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.#repo = new InvoiceRepository(deps.store);
    this.#customers = new CustomerRepository(deps.store);
    this.#events = new EventLog(deps);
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
      lines: priceLines(this.#deps, input.lines, customer.currency),
      memo: input.memo,
      po_number: input.po_number,
      created_at: toIsoInstant(this.#deps.clock.now()),
      issued_on: null,
      due_on: null,
      paid_at: null,
      voided_at: null,
      marked_uncollectible_at: null,
    };
    this.#repo.insert(invoice);
    this.#events.record("invoice.created", invoice.id, { customer: invoice.customer_id });
    return invoice;
  }

  update(id: string, changes: InvoiceChanges): Invoice {
    const invoice = this.#repo.require(id);
    assertDraft(invoice);
    const updated: Invoice = { ...invoice };
    if (changes.memo !== undefined) updated.memo = changes.memo;
    if (changes.po_number !== undefined) updated.po_number = changes.po_number;
    if (changes.lines !== undefined) updated.lines = priceLines(this.#deps, changes.lines, invoice.currency);
    this.#repo.update(updated);
    return updated;
  }

  /** A new draft with the same customer, lines and memo. Prices are copied as they are, not looked up again. */
  duplicate(id: string): Invoice {
    const source = this.#repo.require(id);
    const copy = this.create({
      customer_id: source.customer_id,
      lines: source.lines.map(({ description, quantity, unit_price, tax_rate_id }) => ({ description, quantity, unit_price, tax_rate_id })),
      memo: source.memo,
      po_number: null,
    });
    const lines = copy.lines.map((line, index) => ({ ...line, product_id: source.lines[index].product_id ?? null }));
    const updated = { ...copy, lines };
    this.#repo.update(updated);
    return updated;
  }

  addLine(id: string, line: NewLine): Invoice {
    const invoice = this.#repo.require(id);
    assertDraft(invoice);
    if (invoice.lines.length >= 200) throw new ValidationError("An invoice has at most 200 lines", "lines");
    const updated = { ...invoice, lines: [...invoice.lines, ...priceLines(this.#deps, [line], invoice.currency, invoice.lines.length)] };
    this.#repo.update(updated);
    return updated;
  }

  removeLine(id: string, lineId: string): Invoice {
    const invoice = this.#repo.require(id);
    assertDraft(invoice);
    const lines = invoice.lines.filter((line) => line.id !== lineId);
    if (lines.length === invoice.lines.length) throw new ValidationError(`No such line: ${lineId}`, "line");
    const updated = { ...invoice, lines };
    this.#repo.update(updated);
    return updated;
  }

  deleteDraft(id: string): void {
    assertDraft(this.#repo.require(id));
    this.#repo.delete(id);
  }
}
