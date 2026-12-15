import { money } from "../../money/money.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, INVOICE_NUMBER } from "../columns/common.ts";

const RECEIVED_ON = column("received_on", "Received", "date", "The date the money arrived.");
const PAYMENT_ID = column("payment_id", "Payment", "text", "The payment's id, pay_….");
const AMOUNT = column("amount", "Amount", "amount", "The amount received.");
const METHOD = column("method", "Method", "text", "bank_transfer, card, cash, cheque or other.");
const REFERENCE = column("reference", "Reference", "text", "The bank's or card processor's reference.");

/**
 * Payments received over a period, one line each, oldest first: what the bank statement should show.
 * The same payments as the payments export, with the customer's columns and the report's layouts.
 */
export const paymentsReceived: ReportDefinition = {
  id: "payments-received",
  title: "Payments received",
  description: "Every payment received over a period.",
  params: ["period", "customer", "currency"],
  columns: [RECEIVED_ON.id, PAYMENT_ID.id, INVOICE_NUMBER.id, CUSTOMER_NAME.id, CURRENCY.id, AMOUNT.id, METHOD.id, REFERENCE.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id],
  totals: [AMOUNT.id],
  ownColumns: [RECEIVED_ON, PAYMENT_ID, AMOUNT, METHOD, REFERENCE],
  rows(source, params): ReportRow[] {
    return source.paymentsReceivedIn(params).map((payment) => {
      const invoice = source.invoice(payment.invoice_id);
      const customer = source.customer(invoice.customer_id);
      return makeRow(paymentsReceived, {
        received_on: payment.received_on,
        payment_id: payment.id,
        invoice_number: invoice.number,
        customer_name: customer.name,
        currency: payment.currency,
        amount: money(payment.amount_minor, payment.currency),
        method: payment.method,
        reference: payment.reference,
        customer_id: customer.id,
        customer_email: customer.email,
      });
    });
  },
};
