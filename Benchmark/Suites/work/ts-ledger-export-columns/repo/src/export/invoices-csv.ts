import { toDecimalString } from "../money/money.ts";
import type { InvoiceService } from "../invoices/service.ts";
import { amountCell, toCsv } from "./csv.ts";
import type { Cell } from "./csv.ts";

export interface ExportRange {
  from: string | null;
  to: string | null;
}

export const INVOICE_COLUMNS = [
  "number",
  "status",
  "customer_id",
  "customer_name",
  "currency",
  "issued_on",
  "due_on",
  "subtotal",
  "tax",
  "total",
  "amount_credited",
  "amount_paid",
  "amount_due",
  "po_number",
] as const;

/**
 * Issued invoices whose issue date falls in the range, oldest first, one row each, for the bookkeeper.
 * Drafts are left out: they have no number and are not owed.
 */
export function exportInvoicesCsv(invoices: InvoiceService, range: ExportRange): string {
  const rows: Cell[][] = invoices.repo
    .matching({ issuedFrom: range.from ?? "0000-01-01", issuedTo: range.to ?? "9999-12-31" })
    .filter((invoice) => invoice.status !== "draft")
    .sort((a, b) => (a.issued_on! < b.issued_on! ? -1 : a.issued_on! > b.issued_on! ? 1 : a.number! < b.number! ? -1 : 1))
    .map((invoice) => {
      const { customer, totals } = invoices.details(invoice.id);
      return [
        invoice.number,
        invoice.status,
        customer.id,
        customer.name,
        invoice.currency,
        invoice.issued_on,
        invoice.due_on,
        amountCell(toDecimalString(totals.subtotal)),
        amountCell(toDecimalString(totals.tax)),
        amountCell(toDecimalString(totals.total)),
        amountCell(toDecimalString(totals.credited)),
        amountCell(toDecimalString(totals.paid)),
        amountCell(toDecimalString(totals.due)),
        invoice.po_number,
      ];
    });
  return toCsv(INVOICE_COLUMNS, rows);
}
