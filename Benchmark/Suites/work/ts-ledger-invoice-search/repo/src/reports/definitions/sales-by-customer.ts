import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { average } from "../periods.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, INVOICES, SUBTOTAL, TAX, TOTAL } from "../columns/common.ts";

const AVERAGE_INVOICE = column("average_invoice", "Average invoice", "amount", "The total divided by the number of invoices.");

interface Group {
  customerId: string;
  name: string;
  email: string;
  currency: string;
  invoices: number;
  subtotal: Money;
  tax: Money;
  total: Money;
}

/**
 * Sales by customer over a period: invoices issued in it (not drafts, not void), summed per customer and
 * currency. Credit notes are not taken off; the `credit-notes` report lists them. Sorted by total, the
 * largest first, then by name.
 */
export const salesByCustomer: ReportDefinition = {
  id: "sales-by-customer",
  title: "Sales by customer",
  description: "What was invoiced over a period, per customer.",
  params: ["period", "customer", "currency"],
  columns: [CUSTOMER_NAME.id, CURRENCY.id, INVOICES.id, SUBTOTAL.id, TAX.id, TOTAL.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, AVERAGE_INVOICE.id],
  totals: [INVOICES.id, SUBTOTAL.id, TAX.id, TOTAL.id],
  ownColumns: [AVERAGE_INVOICE],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.invoicesIssuedIn(params)) {
      const customer = source.customer(invoice.customer_id);
      const totals = source.details(invoice.id).totals;
      const key = `${customer.id}|${invoice.currency}`;
      const group = groups.get(key) ?? {
        customerId: customer.id,
        name: customer.name,
        email: customer.email,
        currency: invoice.currency,
        invoices: 0,
        subtotal: zero(invoice.currency),
        tax: zero(invoice.currency),
        total: zero(invoice.currency),
      };
      group.invoices += 1;
      group.subtotal = add(group.subtotal, totals.subtotal);
      group.tax = add(group.tax, totals.tax);
      group.total = add(group.total, totals.total);
      groups.set(key, group);
    }
    return [...groups.values()]
      .sort((a, b) => (a.currency !== b.currency ? (a.currency < b.currency ? -1 : 1) : b.total.minor - a.total.minor || byName(a.name, b.name)))
      .map((group) =>
        makeRow(salesByCustomer, {
          customer_name: group.name,
          currency: group.currency,
          invoices: group.invoices,
          subtotal: group.subtotal,
          tax: group.tax,
          total: group.total,
          customer_id: group.customerId,
          customer_email: group.email,
          average_invoice: average(group.total, group.invoices),
        }),
      );
  },
};
