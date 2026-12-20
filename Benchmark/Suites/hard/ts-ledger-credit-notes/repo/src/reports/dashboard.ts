import { add, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { addMonths } from "../util/dates.ts";
import { monthOf, monthRange, startOfYear } from "./periods.ts";
import { rowRecord } from "./report.ts";
import type { CellValue } from "./report.ts";
import type { ReportService } from "./service.ts";
import type { ReportTable } from "./table.ts";
import { isMoney } from "./columns/cells.ts";

/** How many customers the dashboard ranks. */
export const DASHBOARD_TOP = 5;

export interface DashboardCustomer {
  customerId: string;
  name: string;
  total: Money;
}

/** One currency's figures. Amounts in different currencies are never added together. */
export interface DashboardCurrency {
  currency: string;
  receivables: Money;
  overdue: Money;
  openInvoices: number;
  dso: string | null;
  invoicedThisMonth: Money;
  invoicedLastMonth: Money;
  collectedThisMonth: Money;
  topCustomers: DashboardCustomer[];
}

export interface Dashboard {
  asOf: string;
  currencies: DashboardCurrency[];
}

function records(table: ReportTable): Record<string, CellValue>[] {
  return table.rows.map((row) => rowRecord(table.definition, row));
}

function moneyOf(value: CellValue, currency: string): Money {
  return isMoney(value) ? value : zero(currency);
}

/**
 * The figures on the dashboard, each taken from the report that has it, so that the dashboard and the
 * reports cannot disagree: balances from customer balances, DSO from DSO by month, this and last month's
 * invoicing from sales by customer, collections from collections by month, and the best customers of the
 * year so far from top customers. Layouts do not matter here: the rows are read by column id.
 */
export function buildDashboard(reports: ReportService, asOf: string, currency: string | null): Dashboard {
  const filter = currency === null ? {} : { currency };
  const month = monthRange(monthOf(asOf));
  const lastMonth = monthRange(monthOf(addMonths(month.from, -1, 1)));
  const figures = new Map<string, DashboardCurrency>();
  const entry = (code: string): DashboardCurrency => {
    let found = figures.get(code);
    if (!found) {
      found = {
        currency: code,
        receivables: zero(code),
        overdue: zero(code),
        openInvoices: 0,
        dso: null,
        invoicedThisMonth: zero(code),
        invoicedLastMonth: zero(code),
        collectedThisMonth: zero(code),
        topCustomers: [],
      };
      figures.set(code, found);
    }
    return found;
  };

  for (const row of records(reports.run("customer-balances", { as_of: asOf, ...filter }))) {
    const figure = entry(row.currency as string);
    figure.receivables = add(figure.receivables, moneyOf(row.amount_due, figure.currency));
    figure.overdue = add(figure.overdue, moneyOf(row.overdue, figure.currency));
    figure.openInvoices += row.open_invoices as number;
  }
  for (const row of records(reports.run("dso-by-month", { from: month.from, to: asOf, ...filter }))) {
    if (row.month === monthOf(asOf)) entry(row.currency as string).dso = row.dso as string | null;
  }
  const invoiced = (from: string, to: string, set: (figure: DashboardCurrency, amount: Money) => void) => {
    for (const row of records(reports.run("sales-by-customer", { from, to, ...filter }))) {
      const figure = entry(row.currency as string);
      set(figure, moneyOf(row.total, figure.currency));
    }
  };
  invoiced(month.from, asOf, (figure, amount) => (figure.invoicedThisMonth = add(figure.invoicedThisMonth, amount)));
  invoiced(lastMonth.from, lastMonth.to, (figure, amount) => (figure.invoicedLastMonth = add(figure.invoicedLastMonth, amount)));
  for (const row of records(reports.run("collections-by-month", { from: month.from, to: asOf, ...filter }))) {
    const figure = entry(row.currency as string);
    figure.collectedThisMonth = add(figure.collectedThisMonth, moneyOf(row.collected, figure.currency));
  }
  for (const row of records(reports.run("top-customers", { from: startOfYear(asOf), to: asOf, ...filter }))) {
    const figure = entry(row.currency as string);
    if (figure.topCustomers.length >= DASHBOARD_TOP) continue;
    figure.topCustomers.push({ customerId: row.customer_id as string, name: row.customer_name as string, total: moneyOf(row.total, figure.currency) });
  }
  return { asOf, currencies: [...figures.values()].sort((a, b) => (a.currency < b.currency ? -1 : a.currency > b.currency ? 1 : 0)) };
}
