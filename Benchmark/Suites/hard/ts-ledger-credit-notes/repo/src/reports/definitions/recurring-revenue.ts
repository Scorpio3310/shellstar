import { multiply as multiplyDecimal, parseDecimal } from "../../money/decimal.ts";
import { add, fromDecimal, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { monthsIn } from "../../recurring/schedule.ts";
import type { RecurringSchedule } from "../../recurring/schedule.ts";
import type { ReportSource } from "../source.ts";
import { byName } from "../source.ts";
import { average } from "../periods.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, CUSTOMER_ID, CUSTOMER_NAME } from "../columns/common.ts";

const SCHEDULE_ID = column("schedule_id", "Schedule", "text", "The recurring schedule's id, rec_….");
const INTERVAL = column("interval", "Every", "text", "monthly, quarterly or yearly.");
const PER_INVOICE = column("per_invoice", "Per invoice", "amount", "The net amount of each invoice the schedule makes, before tax.");
const MONTHLY = column("monthly", "Monthly", "amount", "The net amount per month: a quarterly schedule's divided by 3, a yearly one's by 12.");
const NEXT_RUN_ON = column("next_run_on", "Next invoice", "date", "When the schedule makes its next invoice.");
const END_ON = column("end_on", "Ends", "date", "The last date the schedule makes invoices; empty if it runs on.");

/**
 * Recurring revenue on a date: every active schedule that has not ended, with what it bills per invoice
 * and per month, net of tax. Prices that come from a product are the product's price now.
 */
export const recurringRevenue: ReportDefinition = {
  id: "recurring-revenue",
  title: "Recurring revenue",
  description: "What active recurring schedules bill, per invoice and per month.",
  params: ["as_of", "customer", "currency"],
  columns: [CUSTOMER_NAME.id, INTERVAL.id, CURRENCY.id, PER_INVOICE.id, MONTHLY.id, NEXT_RUN_ON.id],
  optional: [SCHEDULE_ID.id, CUSTOMER_ID.id, END_ON.id],
  totals: [MONTHLY.id],
  ownColumns: [SCHEDULE_ID, INTERVAL, PER_INVOICE, MONTHLY, NEXT_RUN_ON, END_ON],
  rows(source, params): ReportRow[] {
    return source
      .activeSchedules()
      .filter((schedule) => schedule.end_on === null || schedule.end_on >= params.asOf)
      .map((schedule) => ({ schedule, customer: source.customer(schedule.customer_id) }))
      .filter(({ schedule }) => params.customerId === null || schedule.customer_id === params.customerId)
      .filter(({ customer }) => params.currency === null || customer.currency === params.currency)
      .sort((a, b) => byName(a.customer.name, b.customer.name) || (a.schedule.id < b.schedule.id ? -1 : 1))
      .map(({ schedule, customer }) => {
        const perInvoice = netPerInvoice(source, schedule, customer.currency);
        return makeRow(recurringRevenue, {
          customer_name: customer.name,
          interval: schedule.interval,
          currency: customer.currency,
          per_invoice: perInvoice,
          monthly: average(perInvoice, monthsIn(schedule.interval)),
          next_run_on: schedule.next_run_on,
          schedule_id: schedule.id,
          customer_id: customer.id,
          end_on: schedule.end_on,
        });
      });
  },
};

/** The net amount of one invoice of a schedule: each line rounded on its own, as invoices are. */
function netPerInvoice(source: ReportSource, schedule: RecurringSchedule, currency: string): Money {
  let net = zero(currency);
  for (const line of schedule.lines) {
    const price = line.unit_price ?? (line.product_id ? source.product(line.product_id)?.prices[currency] : undefined) ?? "0";
    net = add(net, fromDecimal(multiplyDecimal(parseDecimal(line.quantity), parseDecimal(price)), currency));
  }
  return net;
}
