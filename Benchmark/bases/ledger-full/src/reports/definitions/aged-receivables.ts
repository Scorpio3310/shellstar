import { ageInDays, bucketFor, daysOverdue, spread } from "../aging.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import {
  AMOUNT_DUE,
  BUCKET_COLUMNS,
  CURRENCY,
  CUSTOMER_EMAIL,
  CUSTOMER_ID,
  CUSTOMER_NAME,
  DAYS_OVERDUE,
  DUE_DATE,
  INVOICE_NUMBER,
  ISSUED_ON,
  PO_NUMBER,
  STATUS,
} from "../columns/common.ts";

const BUCKET = column("bucket", "Bucket", "text", "The ageing bucket the invoice falls in: Current, 1-30 days, ….");

/**
 * Aged receivables, invoice by invoice: every invoice that was owed at the end of the report's date, with
 * what was due then spread over the ageing buckets. Uncollectible invoices are in it too: they are owed
 * until they are paid or voided. Sorted by customer, then by due date, the oldest first.
 */
export const agedReceivables: ReportDefinition = {
  id: "aged-receivables",
  title: "Aged receivables",
  description: "Invoices still owed on a date, by how long they have been overdue.",
  params: ["as_of", "customer", "currency"],
  columns: [
    INVOICE_NUMBER.id,
    CUSTOMER_NAME.id,
    CURRENCY.id,
    ISSUED_ON.id,
    DUE_DATE.id,
    DAYS_OVERDUE.id,
    ...BUCKET_COLUMNS,
    AMOUNT_DUE.id,
  ],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, PO_NUMBER.id, STATUS.id, BUCKET.id],
  totals: [...BUCKET_COLUMNS, AMOUNT_DUE.id],
  ownColumns: [BUCKET],
  rows(source, params): ReportRow[] {
    const entries = source.receivables(params).map((invoice) => {
      const due = source.amountsOn(invoice.id, params.asOf).due;
      const customer = source.customer(invoice.customer_id);
      const age = ageInDays(invoice.due_on, invoice.issued_on!, params.asOf);
      return {
        invoice,
        customer,
        row: makeRow(agedReceivables, {
          invoice_number: invoice.number,
          customer_name: customer.name,
          currency: invoice.currency,
          issued_on: invoice.issued_on,
          due_date: invoice.due_on,
          days_overdue: daysOverdue(invoice.due_on, invoice.issued_on!, params.asOf),
          ...spread(due, age),
          amount_due: due,
          customer_id: customer.id,
          customer_email: customer.email,
          po_number: invoice.po_number,
          status: invoice.status,
          bucket: bucketFor(age).label,
        }),
      };
    });
    entries.sort(
      (a, b) =>
        byName(a.customer.name, b.customer.name) ||
        (a.customer.id < b.customer.id ? -1 : a.customer.id > b.customer.id ? 1 : 0) ||
        ((a.invoice.due_on ?? "") < (b.invoice.due_on ?? "") ? -1 : (a.invoice.due_on ?? "") > (b.invoice.due_on ?? "") ? 1 : 0) ||
        ((a.invoice.number ?? "") < (b.invoice.number ?? "") ? -1 : 1),
    );
    return entries.map((entry) => entry.row);
  },
};
