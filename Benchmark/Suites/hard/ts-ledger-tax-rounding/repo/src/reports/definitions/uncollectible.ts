import { dateOf } from "../../util/dates.ts";
import { daysOverdue } from "../aging.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { AMOUNT_DUE, CURRENCY, CUSTOMER_ID, CUSTOMER_NAME, DUE_DATE, INVOICE_NUMBER, ISSUED_ON, TOTAL } from "../columns/common.ts";

const MARKED_ON = column("marked_uncollectible_on", "Written off", "date", "The date the invoice was marked uncollectible.");
const OVERDUE_WHEN_MARKED = column("days_overdue_when_marked", "Days overdue then", "count", "How long it had been overdue when it was written off.");

/**
 * Invoices written off: marked uncollectible on or before the report's date and still owed then. For the
 * bad debt line of the accounts. An uncollectible invoice that is paid after all becomes paid and leaves
 * it, for every date.
 */
export const uncollectibleInvoices: ReportDefinition = {
  id: "uncollectible",
  title: "Uncollectible invoices",
  description: "Invoices written off as uncollectible and still owed.",
  params: ["as_of", "customer", "currency"],
  columns: [INVOICE_NUMBER.id, CUSTOMER_NAME.id, CURRENCY.id, ISSUED_ON.id, MARKED_ON.id, AMOUNT_DUE.id],
  optional: [CUSTOMER_ID.id, DUE_DATE.id, TOTAL.id, OVERDUE_WHEN_MARKED.id],
  totals: [AMOUNT_DUE.id, TOTAL.id],
  ownColumns: [MARKED_ON, OVERDUE_WHEN_MARKED],
  rows(source, params): ReportRow[] {
    return source
      .receivables(params)
      .filter((invoice) => source.writtenOffBy(invoice, params.asOf))
      .map((invoice) => ({ invoice, customer: source.customer(invoice.customer_id), amounts: source.amountsOn(invoice.id, params.asOf) }))
      .sort((a, b) => byName(a.customer.name, b.customer.name) || ((a.invoice.number ?? "") < (b.invoice.number ?? "") ? -1 : 1))
      .map(({ invoice, customer, amounts }) => {
        const markedOn = dateOf(invoice.marked_uncollectible_at!);
        return makeRow(uncollectibleInvoices, {
          invoice_number: invoice.number,
          customer_name: customer.name,
          currency: invoice.currency,
          issued_on: invoice.issued_on,
          marked_uncollectible_on: markedOn,
          amount_due: amounts.due,
          customer_id: customer.id,
          due_date: invoice.due_on,
          total: amounts.total,
          days_overdue_when_marked: daysOverdue(invoice.due_on, invoice.issued_on!, markedOn),
        });
      });
  },
};
