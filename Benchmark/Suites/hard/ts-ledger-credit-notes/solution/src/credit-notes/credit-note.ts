/** A credit note is issued, and stays so unless it is voided because it was issued by mistake. */
export type CreditNoteStatus = "issued" | "void";

export interface CreditNote {
  id: string;
  number: string;
  invoice_id: string;
  /** In the invoice currency's minor unit; always positive. */
  amount_minor: number;
  currency: string;
  reason: string;
  /** Absent in data files from before 4.3: those notes are issued. */
  status?: CreditNoteStatus;
  created_at: string;
  /** When it was voided; null (or absent) while it is issued. */
  voided_at?: string | null;
}

export function statusOf(note: CreditNote): CreditNoteStatus {
  return note.status ?? "issued";
}

/** Whether the note still lowers what its invoice is owed: it is not void. */
export function isIssued(note: CreditNote): boolean {
  return statusOf(note) === "issued";
}
