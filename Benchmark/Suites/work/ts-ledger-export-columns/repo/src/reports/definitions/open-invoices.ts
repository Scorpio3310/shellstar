import { ageInDays } from "../aging.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import {
  AMOUNT_CREDITED,
  AMOUNT_DUE,
  AMOUNT_PAID,
  CURRENCY,
  CUSTOMER_ID,
  CUSTOMER_NAME,
  DUE_DATE,
  INVOICE_NUMBER,
  ISSUED_ON,
  PO_NUMBER,
  STATUS,
  TOTAL,
} from "../columns/common.ts";

const DAYS_UNTIL_DUE = column("days_until_due", "Days to due", "count", "Days from the report's date to the due date; negative once overdue.");

/**
 * Open invoices: everything owed at the end of the report's date and not written off, with what was
 * charged, paid and credited by then, and what was left. Unlike the ageing reports it shows the whole
 * invoice, not only what is due. Sorted by due date, the soonest first.
 */
export const openInvoices: ReportDefinition = {
  id: "open-invoices",
  title: "Open invoices",
  description: "Issued invoices not yet paid in full, with what was charged, paid and credited.",
  params: ["as_of", "customer", "currency"],
  columns: [INVOICE_NUMBER.id, CUSTOMER_NAME.id, CURRENCY.id, ISSUED_ON.id, DUE_DATE.id, TOTAL.id, AMOUNT_PAID.id, AMOUNT_CREDITED.id, AMOUNT_DUE.id],
  optional: [CUSTOMER_ID.id, PO_NUMBER.id, STATUS.id, DAYS_UNTIL_DUE.id],
  totals: [TOTAL.id, AMOUNT_PAID.id, AMOUNT_CREDITED.id, AMOUNT_DUE.id],
  ownColumns: [DAYS_UNTIL_DUE],
  rows(source, params): ReportRow[] {
    return source
      .receivables(params)
      .filter((invoice) => !source.writtenOffBy(invoice, params.asOf))
      .map((invoice) => ({ invoice, customer: source.customer(invoice.customer_id), totals: source.amountsOn(invoice.id, params.asOf) }))
      .sort(
        (a, b) =>
          ((a.invoice.due_on ?? "") < (b.invoice.due_on ?? "") ? -1 : (a.invoice.due_on ?? "") > (b.invoice.due_on ?? "") ? 1 : 0) ||
          byName(a.customer.name, b.customer.name) ||
          ((a.invoice.number ?? "") < (b.invoice.number ?? "") ? -1 : 1),
      )
      .map(({ invoice, customer, totals }) =>
        makeRow(openInvoices, {
          invoice_number: invoice.number,
          customer_name: customer.name,
          currency: invoice.currency,
          issued_on: invoice.issued_on,
          due_date: invoice.due_on,
          total: totals.total,
          amount_paid: totals.paid,
          amount_credited: totals.credited,
          amount_due: totals.due,
          customer_id: customer.id,
          po_number: invoice.po_number,
          status: invoice.status,
          days_until_due: -ageInDays(invoice.due_on, invoice.issued_on!, params.asOf),
        }),
      );
  },
};
