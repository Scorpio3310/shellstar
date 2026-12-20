import { add, money, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { PAYMENT_METHODS } from "../../payments/payment.ts";
import { average } from "../periods.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY } from "../columns/common.ts";

const PAYMENT_METHOD = column("payment_method", "Method", "text", "bank_transfer, card, cash, cheque or other.");
const PAYMENTS = column("payments", "Payments", "count", "How many payments the row counts.");
const RECEIVED = column("received", "Received", "amount", "The payments' amounts, added up.");
const AVERAGE_PAYMENT = column("average_payment", "Average payment", "amount", "Received divided by the number of payments.");
const LARGEST_PAYMENT = column("largest_payment", "Largest payment", "amount", "The largest single payment.");

interface Group {
  method: string;
  currency: string;
  count: number;
  received: Money;
  largest: Money;
}

/**
 * Payments over a period by how they were made: for the card processor's fees and the cash book. Methods
 * come in the order the ledger lists them, bank transfers first; methods nobody used are left out.
 */
export const paymentsByMethod: ReportDefinition = {
  id: "payments-by-method",
  title: "Payments by method",
  description: "Payments received over a period, by payment method.",
  params: ["period", "customer", "currency"],
  columns: [PAYMENT_METHOD.id, CURRENCY.id, PAYMENTS.id, RECEIVED.id],
  optional: [AVERAGE_PAYMENT.id, LARGEST_PAYMENT.id],
  totals: [PAYMENTS.id, RECEIVED.id],
  ownColumns: [PAYMENT_METHOD, PAYMENTS, RECEIVED, AVERAGE_PAYMENT, LARGEST_PAYMENT],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const payment of source.paymentsReceivedIn(params)) {
      const amount = money(payment.amount_minor, payment.currency);
      const key = `${payment.method}|${payment.currency}`;
      const group = groups.get(key) ?? { method: payment.method, currency: payment.currency, count: 0, received: zero(payment.currency), largest: zero(payment.currency) };
      group.count += 1;
      group.received = add(group.received, amount);
      if (amount.minor > group.largest.minor) group.largest = amount;
      groups.set(key, group);
    }
    const order = (method: string) => (PAYMENT_METHODS as readonly string[]).indexOf(method);
    return [...groups.values()]
      .sort((a, b) => (a.currency !== b.currency ? (a.currency < b.currency ? -1 : 1) : order(a.method) - order(b.method)))
      .map((group) =>
        makeRow(paymentsByMethod, {
          payment_method: group.method,
          currency: group.currency,
          payments: group.count,
          received: group.received,
          average_payment: average(group.received, group.count),
          largest_payment: group.largest,
        }),
      );
  },
};
