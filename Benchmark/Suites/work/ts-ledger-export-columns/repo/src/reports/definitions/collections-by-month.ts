import { add, money, subtract, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { dateOf } from "../../util/dates.ts";
import { monthOf, monthsBetween } from "../periods.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, MONTH } from "../columns/common.ts";

const INVOICED = column("invoiced", "Invoiced", "amount", "Totals of the invoices issued in the month, tax included.");
const COLLECTED = column("collected", "Collected", "amount", "Payments received in the month, whatever month their invoice is from.");
const CREDITED = column("credited", "Credited", "amount", "Credit notes issued in the month.");
const NET_CHANGE = column("net_change", "Net change", "amount", "Invoiced less collected and credited: how much more is owed at the end of the month than at its start.");

interface Month {
  invoiced: Money;
  collected: Money;
  credited: Money;
}

/**
 * Collections by month: what was invoiced, collected and credited each month of a period, per currency,
 * and how what is owed moved. Every month of the period has a line, as in `revenue-by-month`.
 */
export const collectionsByMonth: ReportDefinition = {
  id: "collections-by-month",
  title: "Collections by month",
  description: "What was invoiced, collected and credited each month.",
  params: ["period", "customer", "currency"],
  columns: [MONTH.id, CURRENCY.id, INVOICED.id, COLLECTED.id, CREDITED.id, NET_CHANGE.id],
  optional: [],
  totals: [INVOICED.id, COLLECTED.id, CREDITED.id, NET_CHANGE.id],
  ownColumns: [INVOICED, COLLECTED, CREDITED, NET_CHANGE],
  rows(source, params): ReportRow[] {
    if (params.from === null || params.to === null) return [];
    const months = new Map<string, Month>();
    const currencies = new Set<string>();
    const entry = (month: string, currency: string): Month => {
      currencies.add(currency);
      const key = `${month}|${currency}`;
      let found = months.get(key);
      if (!found) {
        found = { invoiced: zero(currency), collected: zero(currency), credited: zero(currency) };
        months.set(key, found);
      }
      return found;
    };
    for (const invoice of source.invoicesIssuedIn(params)) {
      const month = entry(monthOf(invoice.issued_on!), invoice.currency);
      month.invoiced = add(month.invoiced, source.details(invoice.id).totals.total);
    }
    for (const payment of source.paymentsReceivedIn(params)) {
      const month = entry(monthOf(payment.received_on), payment.currency);
      month.collected = add(month.collected, money(payment.amount_minor, payment.currency));
    }
    for (const note of source.creditNotesIssuedIn(params)) {
      const month = entry(monthOf(dateOf(note.created_at)), note.currency);
      month.credited = add(month.credited, money(note.amount_minor, note.currency));
    }
    const rows: ReportRow[] = [];
    for (const currency of [...currencies].sort()) {
      for (const month of monthsBetween(params.from, params.to)) {
        const found = months.get(`${month}|${currency}`) ?? { invoiced: zero(currency), collected: zero(currency), credited: zero(currency) };
        rows.push(
          makeRow(collectionsByMonth, {
            month,
            currency,
            invoiced: found.invoiced,
            collected: found.collected,
            credited: found.credited,
            net_change: subtract(subtract(found.invoiced, found.collected), found.credited),
          }),
        );
      }
    }
    return rows;
  },
};
