import { dateOf } from "../../util/dates.ts";
import { money } from "../../money/money.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, CUSTOMER_ID, CUSTOMER_NAME, INVOICE_NUMBER, ISSUED_ON } from "../columns/common.ts";

const CREDIT_NOTE_NUMBER = column("credit_note_number", "Credit note", "text", "The credit note's number, CN-2026-0007.");
const CREDITED_ON = column("credited_on", "Credited", "date", "The date the credit note was issued.");
export const CREDIT_AMOUNT = column("credit_amount", "Amount", "amount", "The amount credited.");
export const REASON = column("reason", "Reason", "text", "Why the customer was credited.");

/**
 * Credit notes issued over a period, oldest first, with the invoice each one reduces. `issued_on` is the
 * invoice's issue date, an optional column for those who reconcile by invoice month.
 */
export const creditNotesIssued: ReportDefinition = {
  id: "credit-notes",
  title: "Credit notes",
  description: "Credit notes issued over a period.",
  params: ["period", "customer", "currency"],
  columns: [CREDIT_NOTE_NUMBER.id, CREDITED_ON.id, INVOICE_NUMBER.id, CUSTOMER_NAME.id, CURRENCY.id, CREDIT_AMOUNT.id, REASON.id],
  optional: [CUSTOMER_ID.id, ISSUED_ON.id],
  totals: [CREDIT_AMOUNT.id],
  ownColumns: [CREDIT_NOTE_NUMBER, CREDITED_ON, CREDIT_AMOUNT, REASON],
  rows(source, params): ReportRow[] {
    return source.creditNotesIssuedIn(params).map((note) => {
      const invoice = source.invoice(note.invoice_id);
      const customer = source.customer(invoice.customer_id);
      return makeRow(creditNotesIssued, {
        credit_note_number: note.number,
        credited_on: dateOf(note.created_at),
        invoice_number: invoice.number,
        customer_name: customer.name,
        currency: note.currency,
        credit_amount: money(note.amount_minor, note.currency),
        reason: note.reason,
        customer_id: customer.id,
        issued_on: invoice.issued_on,
      });
    });
  },
};
