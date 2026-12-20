import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { addDays } from "../../util/dates.ts";
import { monthRange, monthsBetween } from "../periods.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportParams, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, MONTH } from "../columns/common.ts";

/** Sales over this many days, ending on the month's last day, are what DSO divides by. */
export const DSO_WINDOW_DAYS = 90;

const RECEIVABLES = column("receivables", "Receivables", "amount", "What was owed at the end of the month.");
const SALES_90_DAYS = column("sales_90_days", "Sales, 90 days", "amount", "Totals of invoices issued in the 90 days to the end of the month.");
const DSO = column("dso", "DSO", "decimal", "Days sales outstanding: receivables divided by the 90 days' sales, times 90, to one decimal.");

/**
 * Days sales outstanding at the end of each month of a period: how many days of sales are still unpaid.
 * Falling is good. A month without sales in its window has no DSO.
 */
export const dsoByMonth: ReportDefinition = {
  id: "dso-by-month",
  title: "Days sales outstanding",
  description: "How many days of sales were still owed at the end of each month.",
  params: ["period", "customer", "currency"],
  columns: [MONTH.id, CURRENCY.id, RECEIVABLES.id, SALES_90_DAYS.id, DSO.id],
  optional: [],
  totals: [],
  ownColumns: [RECEIVABLES, SALES_90_DAYS, DSO],
  rows(source, params): ReportRow[] {
    if (params.from === null || params.to === null) return [];
    const months = monthsBetween(params.from, params.to);
    const currencies = new Set<string>();
    const byMonth = months.map((month) => {
      const end = monthRange(month).to;
      const owed = sumByCurrency(source.receivables({ ...params, asOf: end }), (id) => source.amountsOn(id, end).due);
      const sold = sumByCurrency(source.invoicesIssuedIn(salesWindow(params, end)), (id) => source.details(id).totals.total);
      for (const currency of [...owed.keys(), ...sold.keys()]) currencies.add(currency);
      return { month, owed, sold };
    });
    const rows: ReportRow[] = [];
    for (const currency of [...currencies].sort()) {
      for (const { month, owed, sold } of byMonth) {
        const receivables = owed.get(currency) ?? zero(currency);
        const sales = sold.get(currency) ?? zero(currency);
        rows.push(makeRow(dsoByMonth, { month, currency, receivables, sales_90_days: sales, dso: daysOutstanding(receivables, sales) }));
      }
    }
    return rows;
  },
};

function salesWindow(params: ReportParams, end: string): ReportParams {
  return { ...params, from: addDays(end, -(DSO_WINDOW_DAYS - 1)), to: end };
}

function sumByCurrency(invoices: readonly { id: string; currency: string }[], amount: (id: string) => Money): Map<string, Money> {
  const sums = new Map<string, Money>();
  for (const invoice of invoices) sums.set(invoice.currency, add(sums.get(invoice.currency) ?? zero(invoice.currency), amount(invoice.id)));
  return sums;
}

/** Receivables over sales times the window, rounded half up to tenths of a day, as a decimal string. */
export function daysOutstanding(receivables: Money, sales: Money): string | null {
  if (sales.minor <= 0) return null;
  const tenths = (BigInt(receivables.minor) * BigInt(DSO_WINDOW_DAYS * 10) * 2n + BigInt(sales.minor)) / (BigInt(sales.minor) * 2n);
  return `${tenths / 10n}.${tenths % 10n}`;
}
