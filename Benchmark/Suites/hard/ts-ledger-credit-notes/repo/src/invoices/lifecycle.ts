import { ConflictError } from "../util/errors.ts";
import type { Invoice, InvoiceStatus } from "./invoice.ts";

/**
 *   draft ──finalize──▶ open ──(paid in full)──▶ paid
 *                        │ ▲
 *          mark_uncollectible │ (paid in full)
 *                        ▼ │
 *                  uncollectible
 *   open and uncollectible invoices without payments can be voided. Drafts are deleted, not voided.
 */
const NEXT: Record<InvoiceStatus, readonly InvoiceStatus[]> = {
  draft: ["open"],
  open: ["paid", "void", "uncollectible"],
  uncollectible: ["paid", "void"],
  paid: [],
  void: [],
};

export function canMove(from: InvoiceStatus, to: InvoiceStatus): boolean {
  return NEXT[from].includes(to);
}

export function assertMove(invoice: Invoice, to: InvoiceStatus): void {
  if (!canMove(invoice.status, to)) {
    throw new ConflictError("invalid_state", `A ${invoice.status} invoice cannot become ${to}`);
  }
}

export function assertDraft(invoice: Invoice): void {
  if (invoice.status !== "draft") {
    throw new ConflictError("invalid_state", `Only drafts can be changed; this invoice is ${invoice.status}`);
  }
}

/** Whether payments and credit notes may be recorded against the invoice. */
export function isPayable(invoice: Invoice): boolean {
  return invoice.status === "open" || invoice.status === "uncollectible";
}
