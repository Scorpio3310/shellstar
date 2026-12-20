import { toDecimalString } from "../money/money.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { InvoiceTotals } from "../invoices/totals.ts";

/**
 * An invoice as the API returns it. Amounts are decimal strings in the invoice's currency, with as many
 * decimals as the currency has; quantities and unit prices are returned as they were sent.
 */
export function serializeInvoice(invoice: Invoice, totals: InvoiceTotals): Record<string, unknown> {
  return {
    id: invoice.id,
    object: "invoice",
    number: invoice.number,
    status: invoice.status,
    customer: invoice.customer_id,
    currency: invoice.currency,
    tax_rounding: totals.taxRounding,
    lines: invoice.lines.map((line, index) => ({
      id: line.id,
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unit_price,
      tax_rate: line.tax_rate_id,
      product: line.product_id ?? null,
      amount: toDecimalString(totals.lines[index].net),
      tax: toDecimalString(totals.lines[index].tax),
    })),
    subtotal: toDecimalString(totals.subtotal),
    tax: toDecimalString(totals.tax),
    total: toDecimalString(totals.total),
    amount_credited: toDecimalString(totals.credited),
    amount_paid: toDecimalString(totals.paid),
    amount_due: toDecimalString(totals.due),
    memo: invoice.memo,
    po_number: invoice.po_number,
    created_at: invoice.created_at,
    issued_on: invoice.issued_on,
    due_on: invoice.due_on,
    paid_at: invoice.paid_at,
    voided_at: invoice.voided_at,
    marked_uncollectible_at: invoice.marked_uncollectible_at,
  };
}
