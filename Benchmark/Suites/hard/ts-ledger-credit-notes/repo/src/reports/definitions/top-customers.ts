import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { percentOf } from "../ratios.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { AMOUNT_PAID, CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, INVOICES, TOTAL } from "../columns/common.ts";

const RANK = column("rank", "Rank", "count", "1 for the customer invoiced the most in the currency; ties share a rank.");
const SHARE = column("share", "Share", "percent", "The customer's part of everything invoiced in the currency over the period.");

interface Entry {
  customerId: string;
  name: string;
  email: string;
  currency: string;
  invoices: number;
  total: Money;
  paid: Money;
}

/**
 * Customers ranked by what was invoiced to them over a period (totals with tax, void invoices left out),
 * in each currency, with their share of it. `amount_paid` is what had been paid on those invoices by the
 * period's end. Two customers with the same total share a rank, and the next rank is skipped: 1, 2, 2, 4.
 */
export const topCustomers: ReportDefinition = {
  id: "top-customers",
  title: "Top customers",
  description: "Customers ranked by what was invoiced to them over a period.",
  params: ["period", "currency"],
  columns: [RANK.id, CUSTOMER_NAME.id, CURRENCY.id, INVOICES.id, TOTAL.id, SHARE.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, AMOUNT_PAID.id],
  totals: [INVOICES.id, TOTAL.id, AMOUNT_PAID.id],
  ownColumns: [RANK, SHARE],
  rows(source, params): ReportRow[] {
    const entries = new Map<string, Entry>();
    const grand = new Map<string, Money>();
    for (const invoice of source.invoicesIssuedIn(params)) {
      const customer = source.customer(invoice.customer_id);
      const amounts = source.amountsOn(invoice.id, params.to ?? params.asOf);
      const key = `${invoice.currency}|${customer.id}`;
      const entry = entries.get(key) ?? {
        customerId: customer.id,
        name: customer.name,
        email: customer.email,
        currency: invoice.currency,
        invoices: 0,
        total: zero(invoice.currency),
        paid: zero(invoice.currency),
      };
      entry.invoices += 1;
      entry.total = add(entry.total, amounts.total);
      entry.paid = add(entry.paid, amounts.paid);
      entries.set(key, entry);
      grand.set(invoice.currency, add(grand.get(invoice.currency) ?? zero(invoice.currency), amounts.total));
    }
    const sorted = [...entries.values()].sort(
      (a, b) => (a.currency !== b.currency ? (a.currency < b.currency ? -1 : 1) : b.total.minor - a.total.minor || byName(a.name, b.name)),
    );
    const rows: ReportRow[] = [];
    let position = 0;
    let rank = 0;
    let previous: Entry | null = null;
    for (const entry of sorted) {
      if (previous === null || previous.currency !== entry.currency) position = 0;
      position += 1;
      if (previous === null || previous.currency !== entry.currency || previous.total.minor !== entry.total.minor) rank = position;
      previous = entry;
      rows.push(
        makeRow(topCustomers, {
          rank,
          customer_name: entry.name,
          currency: entry.currency,
          invoices: entry.invoices,
          total: entry.total,
          share: percentOf(entry.total.minor, grand.get(entry.currency)!.minor),
          customer_id: entry.customerId,
          customer_email: entry.email,
          amount_paid: entry.paid,
        }),
      );
    }
    return rows;
  },
};
