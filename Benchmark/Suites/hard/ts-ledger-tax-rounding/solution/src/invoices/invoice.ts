export type InvoiceStatus = "draft" | "open" | "paid" | "void" | "uncollectible";

export const INVOICE_STATUSES: readonly InvoiceStatus[] = ["draft", "open", "paid", "void", "uncollectible"];

export interface LineItem {
  id: string;
  description: string;
  /** A decimal string, such as "3" or "2.5" (hours). */
  quantity: string;
  /** A decimal string in the invoice's currency, before tax. May have more decimals than the currency. */
  unit_price: string;
  tax_rate_id: string | null;
  /** The product the line was made from, if any. Lines saved before 4.1 have none. */
  product_id?: string | null;
}

import type { TaxRounding } from "../tax/rounding.ts";

/**
 * An invoice as stored. Amounts are not stored: they follow from the lines, the tax rates, the payments
 * and the credit notes, and `computeTotals` works them out whenever they are needed.
 */
export interface Invoice {
  id: string;
  number: string | null;
  customer_id: string;
  currency: string;
  status: InvoiceStatus;
  lines: LineItem[];
  memo: string | null;
  po_number: string | null;
  created_at: string;
  issued_on: string | null;
  due_on: string | null;
  paid_at: string | null;
  voided_at: string | null;
  marked_uncollectible_at: string | null;
  /**
   * The customer's `tax_rounding` when the invoice was finalized, kept for good. Drafts have none and follow
   * their customer; invoices issued before 4.3 have none and were issued with `line`.
   */
  tax_rounding?: TaxRounding;
}

export function isStatus(text: string): text is InvoiceStatus {
  return (INVOICE_STATUSES as readonly string[]).includes(text);
}
