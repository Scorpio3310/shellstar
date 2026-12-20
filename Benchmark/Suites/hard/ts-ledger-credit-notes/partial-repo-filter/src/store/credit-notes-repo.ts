import { NotFoundError } from "../util/errors.ts";
import { newestFirst } from "./page.ts";
import type { Store } from "./store.ts";
import { isIssued } from "../credit-notes/credit-note.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";

export class CreditNoteRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  require(id: string): CreditNote {
    const note = this.#store.creditNotes.get(id);
    if (!note) throw new NotFoundError("credit note", id);
    return note;
  }

  /** The invoice's credit notes that count: void ones are left out, so totals, statements and reports skip them. */
  forInvoice(invoiceId: string): CreditNote[] {
    return this.#store.creditNotes
      .all()
      .filter((note) => note.invoice_id === invoiceId && isIssued(note))
      .sort(newestFirst);
  }

  all(): CreditNote[] {
    return this.#store.creditNotes.all().sort(newestFirst);
  }

  insert(note: CreditNote): void {
    this.#store.creditNotes.insert(note);
  }

  update(note: CreditNote): void {
    this.#store.creditNotes.update(note);
  }
}
