import { money, toDecimalString } from "../money/money.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";

export function serializeCreditNote(note: CreditNote): Record<string, unknown> {
  return {
    id: note.id,
    object: "credit_note",
    number: note.number,
    invoice: note.invoice_id,
    amount: toDecimalString(money(note.amount_minor, note.currency)),
    currency: note.currency,
    reason: note.reason,
    created_at: note.created_at,
  };
}
