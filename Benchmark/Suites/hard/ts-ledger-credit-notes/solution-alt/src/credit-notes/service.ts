import { ConflictError, ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { compare, isPositive, money, parseAmount, toDecimalString } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { CreditNoteRepository } from "../store/credit-notes-repo.ts";
import { asInput, rejectUnknown, requireString } from "../validation/fields.ts";
import { nextCreditNoteNumber } from "../invoices/numbering.ts";
import { isPayable } from "../invoices/lifecycle.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import type { CreditNote } from "./credit-note.ts";

export interface NewCreditNote {
  invoice_id: string;
  amount: string;
  reason: string;
}

export function parseNewCreditNote(body: unknown): NewCreditNote {
  const input = asInput(body);
  rejectUnknown(input, ["invoice", "amount", "reason"]);
  if (typeof input.amount !== "string") {
    throw new ValidationError('amount must be a decimal number in a string, such as "12.50"', "amount");
  }
  return {
    invoice_id: requireString(input, "invoice", 40),
    amount: input.amount.trim(),
    reason: requireString(input, "reason", 500),
  };
}

export class CreditNoteService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly repo: CreditNoteRepository;

  constructor(deps: Deps, invoices: InvoiceService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.repo = new CreditNoteRepository(deps.store);
  }

  /** Lowers what is due on an open or uncollectible invoice, at most to nothing. */
  issue(input: NewCreditNote): CreditNote {
    const invoice = this.#invoices.repo.find(input.invoice_id);
    if (!invoice) throw new ValidationError(`No such invoice: ${input.invoice_id}`, "invoice");
    if (!isPayable(invoice)) {
      throw new ConflictError("invoice_not_creditable", `A ${invoice.status} invoice takes no credit notes`);
    }
    let amount: Money;
    try {
      amount = parseAmount(input.amount, invoice.currency);
    } catch (error) {
      throw new ValidationError((error as Error).message, "amount");
    }
    if (!isPositive(amount)) throw new ValidationError("amount must be more than zero", "amount");
    const due = this.#invoices.totalsFor(invoice).due;
    if (compare(amount, due) > 0) {
      throw new ConflictError("credit_exceeds_due", `At most ${toDecimalString(due)} ${due.currency} can be credited`);
    }
    const now = this.#deps.clock.now();
    const note: CreditNote = {
      id: this.#deps.ids.next("cn"),
      number: nextCreditNoteNumber(this.#deps.store.sequences, now.getUTCFullYear()),
      invoice_id: invoice.id,
      amount_minor: amount.minor,
      currency: invoice.currency,
      reason: input.reason,
      status: "issued",
      created_at: toIsoInstant(now),
      voided_at: null,
    };
    this.repo.insert(note);
    new EventLog(this.#deps).record("credit_note.issued", note.id, {
      invoice: invoice.id,
      number: note.number,
      amount: toDecimalString(amount),
    });
    this.#invoices.settle(invoice.id);
    return note;
  }

  /** Voids a note issued by mistake. Its invoice owes the amount again; one the note had paid is reopened. */
  void(id: string): CreditNote {
    const note = this.repo.require(id);
    if (note.status === "void") throw new ConflictError("invalid_state", `Credit note ${note.number} is void already`);
    const now = toIsoInstant(this.#deps.clock.now());
    const voided: CreditNote = { ...note, status: "void", voided_at: now };
    this.repo.update(voided);
    const invoice = this.#invoices.repo.require(note.invoice_id);
    if (invoice.status === "paid" && isPositive(this.#invoices.totalsFor(invoice).due)) {
      this.#invoices.repo.update({
        ...invoice,
        status: invoice.marked_uncollectible_at === null ? "open" : "uncollectible",
        paid_at: null,
      });
    }
    new EventLog(this.#deps).record("credit_note.voided", note.id, {
      invoice: note.invoice_id,
      number: note.number,
      amount: toDecimalString(money(note.amount_minor, note.currency)),
    });
    return voided;
  }

  forInvoice(invoiceId: string): CreditNote[] {
    return this.repo.forInvoice(invoiceId);
  }

  get(id: string): CreditNote {
    return this.repo.require(id);
  }
}
