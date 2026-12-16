import { allocate, money, toDecimalString, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { addDays, addMonths, daysBetween } from "../util/dates.ts";
import { monthsIn } from "./schedule.ts";
import type { RecurringSchedule } from "./schedule.ts";

/** The period a schedule last invoiced: from the day it was invoiced for to the day before the next run. */
export interface BillingPeriod {
  start_on: string;
  end_on: string;
  /** Calendar days in the period, both ends counted. */
  days: number;
}

/** The current period, or null for a schedule that has not made an invoice yet. */
export function currentPeriod(schedule: RecurringSchedule): BillingPeriod | null {
  if (schedule.last_invoice_id === null) return null;
  const start = addMonths(schedule.next_run_on, -monthsIn(schedule.interval), schedule.anchor_day);
  return { start_on: start, end_on: addDays(schedule.next_run_on, -1), days: daysBetween(start, schedule.next_run_on) };
}

/** Days from `from` to the period's last day, both counted. */
export function daysLeft(period: BillingPeriod, from: string): number {
  return daysBetween(from, period.end_on) + 1;
}

/** `amount` times `left / days`, rounded half up to the minor unit. Amounts here are never negative. */
export function prorate(amount: Money, left: number, days: number): Money {
  const scaled = BigInt(amount.minor) * BigInt(left);
  const divisor = BigInt(days);
  let units = scaled / divisor;
  if ((scaled % divisor) * 2n >= divisor) units += 1n;
  return money(Number(units), amount.currency);
}

/**
 * Splits a prorated amount over a plan's lines in proportion to their full amounts, so that the parts add up
 * to it exactly: largest remainder, the earlier line first among equals (`allocate`).
 */
export function split(amount: Money, fullAmounts: readonly Money[]): Money[] {
  const weights = fullAmounts.map((full) => full.minor);
  if (weights.every((weight) => weight === 0)) return fullAmounts.map(() => zero(amount.currency));
  return allocate(amount, weights);
}

/** A line of a proration: one unit at the prorated amount, negative for a credit. */
export interface ProrationLine {
  description: string;
  quantity: string;
  unit_price: string;
  tax_rate_id: string | null;
}

export function prorationLine(kind: "credit" | "charge", description: string, amount: Money, from: string, to: string, taxRateId: string | null): ProrationLine {
  const label = kind === "credit" ? "Unused time on" : "Remaining time on";
  const signed = kind === "credit" ? money(-amount.minor, amount.currency) : amount;
  return {
    description: `${label} ${description} from ${from} to ${to}`,
    quantity: "1",
    unit_price: toDecimalString(signed),
    tax_rate_id: taxRateId,
  };
}
