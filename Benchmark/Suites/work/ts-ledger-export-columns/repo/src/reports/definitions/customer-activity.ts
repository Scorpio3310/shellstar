import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { dateOf, daysBetween } from "../../util/dates.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { AMOUNT_DUE, AMOUNT_PAID, CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, INVOICES } from "../columns/common.ts";
import { LAST_PAYMENT_ON } from "./customer-balances.ts";

const FIRST_INVOICE_ON = column("first_invoice_on", "First invoice", "date", "When the customer's first invoice in the currency was issued.");
const LAST_INVOICE_ON = column("last_invoice_on", "Last invoice", "date", "When their latest invoice in the currency was issued, on or before the report's date.");
const LIFETIME_INVOICED = column("lifetime_invoiced", "Invoiced", "amount", "Every invoice's total up to the report's date, void ones left out.");
const DAYS_SINCE_LAST_INVOICE = column("days_since_last_invoice", "Days since", "count", "Days from the last invoice to the report's date.");

interface Activity {
  customerId: string;
  currency: string;
  first: string;
  last: string;
  invoices: number;
  invoiced: Money;
  paid: Money;
  due: Money;
}

/**
 * Each customer's history with us up to a date, per currency: when they were first and last invoiced, how
 * much in all, what they have paid and what they still owe. Customers never invoiced are left out.
 * Sorted by name.
 */
export const customerActivity: ReportDefinition = {
  id: "customer-activity",
  title: "Customer activity",
  description: "Each customer's invoices and payments from the first to a date.",
  params: ["as_of", "customer", "currency"],
  columns: [CUSTOMER_NAME.id, CURRENCY.id, FIRST_INVOICE_ON.id, LAST_INVOICE_ON.id, INVOICES.id, LIFETIME_INVOICED.id, AMOUNT_PAID.id, AMOUNT_DUE.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, LAST_PAYMENT_ON.id, DAYS_SINCE_LAST_INVOICE.id],
  totals: [INVOICES.id, LIFETIME_INVOICED.id, AMOUNT_PAID.id, AMOUNT_DUE.id],
  ownColumns: [FIRST_INVOICE_ON, LAST_INVOICE_ON, LIFETIME_INVOICED, DAYS_SINCE_LAST_INVOICE],
  rows(source, params): ReportRow[] {
    const activity = new Map<string, Activity>();
    for (const invoice of source.issuedInvoices()) {
      const issued = invoice.issued_on!;
      if (issued > params.asOf || !source.matches(invoice, params)) continue;
      if (invoice.status === "void" && invoice.voided_at !== null && dateOf(invoice.voided_at) <= params.asOf) continue;
      const amounts = source.amountsOn(invoice.id, params.asOf);
      const key = `${invoice.customer_id}|${invoice.currency}`;
      const entry = activity.get(key) ?? {
        customerId: invoice.customer_id,
        currency: invoice.currency,
        first: issued,
        last: issued,
        invoices: 0,
        invoiced: zero(invoice.currency),
        paid: zero(invoice.currency),
        due: zero(invoice.currency),
      };
      entry.invoices += 1;
      if (issued < entry.first) entry.first = issued;
      if (issued > entry.last) entry.last = issued;
      entry.invoiced = add(entry.invoiced, amounts.total);
      entry.paid = add(entry.paid, amounts.paid);
      if (!source.writtenOffBy(invoice, params.asOf)) entry.due = add(entry.due, amounts.due);
      activity.set(key, entry);
    }
    return [...activity.values()]
      .map((entry) => ({ entry, customer: source.customer(entry.customerId) }))
      .sort((a, b) => byName(a.customer.name, b.customer.name) || (a.entry.currency < b.entry.currency ? -1 : 1))
      .map(({ entry, customer }) =>
        makeRow(customerActivity, {
          customer_name: customer.name,
          currency: entry.currency,
          first_invoice_on: entry.first,
          last_invoice_on: entry.last,
          invoices: entry.invoices,
          lifetime_invoiced: entry.invoiced,
          amount_paid: entry.paid,
          amount_due: entry.due,
          customer_id: customer.id,
          customer_email: customer.email,
          last_payment_on: source.lastPaymentOn(customer.id, params.asOf),
          days_since_last_invoice: daysBetween(entry.last, params.asOf),
        }),
      );
  },
};
