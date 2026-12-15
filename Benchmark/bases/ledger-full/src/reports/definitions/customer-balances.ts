import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { ageInDays } from "../aging.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { AMOUNT_DUE, CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, PAYMENT_TERMS_DAYS } from "../columns/common.ts";

const OPEN_INVOICES = column("open_invoices", "Open invoices", "count", "Invoices with something still due.");
const OVERDUE = column("overdue", "Overdue", "amount", "The part of what is due that is past its due date.");
export const LAST_PAYMENT_ON = column("last_payment_on", "Last payment", "date", "When the customer last paid anything, on or before the report's date.");

interface Balance {
  customerId: string;
  name: string;
  email: string;
  terms: number;
  currency: string;
  open: number;
  due: Money;
  overdue: Money;
}

/**
 * Customer balances on a date: per customer and currency, how many invoices are still owed, how much, how
 * much of it is overdue, and when they last paid. Customers who owe nothing are left out. Sorted by what
 * is due, the largest first.
 */
export const customerBalances: ReportDefinition = {
  id: "customer-balances",
  title: "Customer balances",
  description: "What each customer owes on a date, and how much of it is overdue.",
  params: ["as_of", "customer", "currency"],
  columns: [CUSTOMER_ID.id, CUSTOMER_NAME.id, CURRENCY.id, OPEN_INVOICES.id, AMOUNT_DUE.id, OVERDUE.id, LAST_PAYMENT_ON.id],
  optional: [CUSTOMER_EMAIL.id, PAYMENT_TERMS_DAYS.id],
  totals: [OPEN_INVOICES.id, AMOUNT_DUE.id, OVERDUE.id],
  ownColumns: [OPEN_INVOICES, OVERDUE, LAST_PAYMENT_ON],
  rows(source, params): ReportRow[] {
    const balances = new Map<string, Balance>();
    for (const invoice of source.receivables(params)) {
      const customer = source.customer(invoice.customer_id);
      const key = `${customer.id}|${invoice.currency}`;
      const balance = balances.get(key) ?? {
        customerId: customer.id,
        name: customer.name,
        email: customer.email,
        terms: customer.payment_terms_days,
        currency: invoice.currency,
        open: 0,
        due: zero(invoice.currency),
        overdue: zero(invoice.currency),
      };
      const due = source.amountsOn(invoice.id, params.asOf).due;
      balance.open += 1;
      balance.due = add(balance.due, due);
      if (ageInDays(invoice.due_on, invoice.issued_on!, params.asOf) > 0) balance.overdue = add(balance.overdue, due);
      balances.set(key, balance);
    }
    return [...balances.values()]
      .sort((a, b) => (a.currency !== b.currency ? (a.currency < b.currency ? -1 : 1) : b.due.minor - a.due.minor || byName(a.name, b.name)))
      .map((balance) =>
        makeRow(customerBalances, {
          customer_id: balance.customerId,
          customer_name: balance.name,
          currency: balance.currency,
          open_invoices: balance.open,
          amount_due: balance.due,
          overdue: balance.overdue,
          last_payment_on: source.lastPaymentOn(balance.customerId, params.asOf),
          customer_email: balance.email,
          payment_terms_days: balance.terms,
        }),
      );
  },
};
