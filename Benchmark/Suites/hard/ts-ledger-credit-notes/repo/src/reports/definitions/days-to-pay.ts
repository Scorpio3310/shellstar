import { daysBetween, inRange } from "../../util/dates.ts";
import type { Invoice } from "../../invoices/invoice.ts";
import type { ReportSource } from "../source.ts";
import { byName } from "../source.ts";
import { largerRatio, ratio } from "../ratios.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, CUSTOMER_EMAIL, CUSTOMER_ID, CUSTOMER_NAME, INVOICES, PAYMENT_TERMS_DAYS } from "../columns/common.ts";

const AVERAGE_DAYS_TO_PAY = column("average_days_to_pay", "Days to pay", "decimal", "From issue to the payment that settled the invoice, on average.");
const AVERAGE_DAYS_LATE = column("average_days_late", "Days late", "decimal", "Days past the due date the invoices were settled, on average; early counts as 0.");
const PAID_LATE = column("paid_late", "Paid late", "count", "Invoices settled after their due date.");
const LONGEST = column("longest_days_to_pay", "Longest", "count", "The most days any of the invoices took.");

/**
 * The day a payment settled an invoice in full: the payment that brought what is due to nothing. Null for
 * an invoice that is not settled, or that only credit notes settled, which says nothing of how its
 * customer pays.
 */
export function settledOn(source: ReportSource, invoice: Invoice): string | null {
  const payments = source
    .details(invoice.id)
    .payments.slice()
    .sort((a, b) => (a.received_on < b.received_on ? -1 : a.received_on > b.received_on ? 1 : 0));
  for (const payment of payments) {
    if (source.amountsOn(invoice.id, payment.received_on).due.minor === 0) return payment.received_on;
  }
  return null;
}

interface Group {
  customerId: string;
  currency: string;
  invoices: number;
  days: number;
  late: number;
  paidLate: number;
  longest: number;
}

/**
 * How long customers take to pay: invoices settled by a payment received in the period, per customer and
 * currency. The slowest payers come first.
 */
export const daysToPay: ReportDefinition = {
  id: "days-to-pay",
  title: "Days to pay",
  description: "How long customers took to pay the invoices they settled over a period.",
  params: ["period", "customer", "currency"],
  columns: [CUSTOMER_NAME.id, CURRENCY.id, INVOICES.id, AVERAGE_DAYS_TO_PAY.id, AVERAGE_DAYS_LATE.id, PAID_LATE.id, LONGEST.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, PAYMENT_TERMS_DAYS.id],
  totals: [INVOICES.id, PAID_LATE.id],
  ownColumns: [AVERAGE_DAYS_TO_PAY, AVERAGE_DAYS_LATE, PAID_LATE, LONGEST],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.issuedInvoices()) {
      if (invoice.status === "void" || !source.matches(invoice, params)) continue;
      const settled = settledOn(source, invoice);
      if (settled === null || !inRange(settled, params.from, params.to)) continue;
      const days = Math.max(0, daysBetween(invoice.issued_on!, settled));
      const late = Math.max(0, daysBetween(invoice.due_on ?? invoice.issued_on!, settled));
      const key = `${invoice.customer_id}|${invoice.currency}`;
      const group = groups.get(key) ?? { customerId: invoice.customer_id, currency: invoice.currency, invoices: 0, days: 0, late: 0, paidLate: 0, longest: 0 };
      group.invoices += 1;
      group.days += days;
      group.late += late;
      if (late > 0) group.paidLate += 1;
      group.longest = Math.max(group.longest, days);
      groups.set(key, group);
    }
    return [...groups.values()]
      .sort((a, b) => {
        if (largerRatio(a.days, a.invoices, b.days, b.invoices)) return -1;
        if (largerRatio(b.days, b.invoices, a.days, a.invoices)) return 1;
        return byName(source.customer(a.customerId).name, source.customer(b.customerId).name) || (a.currency < b.currency ? -1 : 1);
      })
      .map((group) => {
        const customer = source.customer(group.customerId);
        return makeRow(daysToPay, {
          customer_name: customer.name,
          currency: group.currency,
          invoices: group.invoices,
          average_days_to_pay: ratio(group.days, group.invoices),
          average_days_late: ratio(group.late, group.invoices),
          paid_late: group.paidLate,
          longest_days_to_pay: group.longest,
          customer_id: customer.id,
          customer_email: customer.email,
          payment_terms_days: customer.payment_terms_days,
        });
      });
  },
};
