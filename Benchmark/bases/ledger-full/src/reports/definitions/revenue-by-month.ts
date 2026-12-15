import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { monthOf, monthsBetween } from "../periods.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { AMOUNT_PAID, CURRENCY, INVOICES, MONTH, SUBTOTAL, TAX, TOTAL } from "../columns/common.ts";

interface Month {
  month: string;
  currency: string;
  invoices: number;
  subtotal: Money;
  tax: Money;
  total: Money;
  paid: Money;
}

/**
 * Revenue by month over a period: invoices issued each month, per currency, and how much of them has been
 * paid so far. Every month of the period has a line in every currency that has any, so that a chart of it
 * has no gaps.
 */
export const revenueByMonth: ReportDefinition = {
  id: "revenue-by-month",
  title: "Revenue by month",
  description: "What was invoiced each month, and how much of it has been paid.",
  params: ["period", "customer", "currency"],
  columns: [MONTH.id, CURRENCY.id, INVOICES.id, SUBTOTAL.id, TAX.id, TOTAL.id, AMOUNT_PAID.id],
  optional: [],
  totals: [INVOICES.id, SUBTOTAL.id, TAX.id, TOTAL.id, AMOUNT_PAID.id],
  ownColumns: [],
  rows(source, params): ReportRow[] {
    const byKey = new Map<string, Month>();
    const currencies = new Set<string>();
    for (const invoice of source.invoicesIssuedIn(params)) {
      const totals = source.details(invoice.id).totals;
      const month = monthOf(invoice.issued_on!);
      const key = `${month}|${invoice.currency}`;
      currencies.add(invoice.currency);
      const entry = byKey.get(key) ?? empty(month, invoice.currency);
      entry.invoices += 1;
      entry.subtotal = add(entry.subtotal, totals.subtotal);
      entry.tax = add(entry.tax, totals.tax);
      entry.total = add(entry.total, totals.total);
      entry.paid = add(entry.paid, totals.paid);
      byKey.set(key, entry);
    }
    if (params.from === null || params.to === null) return [];
    const rows: ReportRow[] = [];
    for (const currency of [...currencies].sort()) {
      for (const month of monthsBetween(params.from, params.to)) {
        const entry = byKey.get(`${month}|${currency}`) ?? empty(month, currency);
        rows.push(
          makeRow(revenueByMonth, {
            month: entry.month,
            currency: entry.currency,
            invoices: entry.invoices,
            subtotal: entry.subtotal,
            tax: entry.tax,
            total: entry.total,
            amount_paid: entry.paid,
          }),
        );
      }
    }
    return rows;
  },
};

function empty(month: string, currency: string): Month {
  return { month, currency, invoices: 0, subtotal: zero(currency), tax: zero(currency), total: zero(currency), paid: zero(currency) };
}
