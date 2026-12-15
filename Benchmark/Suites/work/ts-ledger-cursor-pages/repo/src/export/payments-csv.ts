import { money, toDecimalString } from "../money/money.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { PaymentService } from "../payments/service.ts";
import { amountCell, toCsv } from "./csv.ts";
import type { Cell } from "./csv.ts";
import type { ExportRange } from "./invoices-csv.ts";

export const PAYMENT_COLUMNS = [
  "payment_id",
  "received_on",
  "invoice_number",
  "customer_name",
  "currency",
  "amount",
  "method",
  "reference",
] as const;

/** Payments received in the range, oldest first. */
export function exportPaymentsCsv(payments: PaymentService, invoices: InvoiceService, range: ExportRange): string {
  const rows: Cell[][] = payments.repo
    .matching({ receivedFrom: range.from ?? undefined, receivedTo: range.to ?? undefined })
    .reverse()
    .map((payment) => {
      const { invoice, customer } = invoices.details(payment.invoice_id);
      return [
        payment.id,
        payment.received_on,
        invoice.number,
        customer.name,
        payment.currency,
        amountCell(toDecimalString(money(payment.amount_minor, payment.currency))),
        payment.method,
        payment.reference,
      ];
    });
  return toCsv(PAYMENT_COLUMNS, rows);
}
