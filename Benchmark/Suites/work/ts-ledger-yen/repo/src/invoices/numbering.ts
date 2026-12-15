import type { Sequences } from "../store/store.ts";

/**
 * Invoice numbers run per calendar year without gaps: INV-2026-0001, INV-2026-0002, … A number is given
 * when an invoice is finalized, never to a draft, so deleting drafts leaves no holes.
 */
export function nextInvoiceNumber(sequences: Sequences, year: number): string {
  return `INV-${year}-${String(sequences.next(`invoice:${year}`)).padStart(4, "0")}`;
}

export function nextCreditNoteNumber(sequences: Sequences, year: number): string {
  return `CN-${year}-${String(sequences.next(`credit-note:${year}`)).padStart(4, "0")}`;
}

const NUMBER = /^(INV|CN)-(\d{4})-(\d{4,})$/;

export function isDocumentNumber(text: string): boolean {
  return NUMBER.test(text);
}
