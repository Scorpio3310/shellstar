import { addMonths, parseIsoDate } from "../util/dates.ts";
import { money } from "../money/money.ts";
import type { Money } from "../money/money.ts";

/** The month of a date, `2026-03`. */
export function monthOf(isoDate: string): string {
  return isoDate.slice(0, 7);
}

/** Every month from the one `from` falls in to the one `to` falls in, both included: `["2026-01", "2026-02"]`. */
export function monthsBetween(from: string, to: string): string[] {
  const months: string[] = [];
  let cursor = `${monthOf(from)}-01`;
  const last = monthOf(to);
  while (monthOf(cursor) <= last) {
    months.push(monthOf(cursor));
    cursor = addMonths(cursor, 1, 1);
  }
  return months;
}

/** The first and last day of a month, `2026-02` → 2026-02-01 and 2026-02-28. */
export function monthRange(month: string): { from: string; to: string } {
  const from = `${month}-01`;
  const next = parseIsoDate(addMonths(from, 1, 1));
  const last = new Date(next.getTime() - 24 * 60 * 60 * 1000);
  return { from, to: last.toISOString().slice(0, 10) };
}

/** The first day of the year a date falls in. */
export function startOfYear(isoDate: string): string {
  return `${isoDate.slice(0, 4)}-01-01`;
}

/**
 * Periods a saved report names instead of dates, so that "last month's sales" stays last month's. Each is
 * worked out from the day the report runs; "this" periods end on that day, "last" ones are whole.
 */
export type RelativePeriod = "this_month" | "last_month" | "this_quarter" | "last_quarter" | "this_year" | "last_year";

export const RELATIVE_PERIODS: readonly RelativePeriod[] = ["this_month", "last_month", "this_quarter", "last_quarter", "this_year", "last_year"];

export function isRelativePeriod(text: string): text is RelativePeriod {
  return (RELATIVE_PERIODS as readonly string[]).includes(text);
}

function startOfQuarter(isoDate: string): string {
  const month = Number(isoDate.slice(5, 7));
  const first = month - ((month - 1) % 3);
  return `${isoDate.slice(0, 4)}-${String(first).padStart(2, "0")}-01`;
}

function dayBefore(isoDate: string): string {
  const date = parseIsoDate(isoDate);
  return new Date(date.getTime() - 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
}

/** A relative period as dates, both ends included, seen from `today`. */
export function resolvePeriod(period: RelativePeriod, today: string): { from: string; to: string } {
  switch (period) {
    case "this_month":
      return { from: `${monthOf(today)}-01`, to: today };
    case "last_month": {
      const from = addMonths(`${monthOf(today)}-01`, -1, 1);
      return monthRange(monthOf(from));
    }
    case "this_quarter":
      return { from: startOfQuarter(today), to: today };
    case "last_quarter": {
      const start = startOfQuarter(today);
      return { from: addMonths(start, -3, 1), to: dayBefore(start) };
    }
    case "this_year":
      return { from: startOfYear(today), to: today };
    case "last_year": {
      const year = Number(today.slice(0, 4)) - 1;
      return { from: `${year}-01-01`, to: `${year}-12-31` };
    }
  }
}

/**
 * An amount divided by a count, rounded half up to the minor unit, for averages: 100.00 over 3 invoices is
 * 33.33, 0.05 over 2 is 0.03. Integers only, so that no float is ever involved.
 */
export function average(total: Money, count: number): Money {
  if (!Number.isInteger(count) || count <= 0) throw new RangeError(`cannot average over ${count}`);
  const units = BigInt(total.minor);
  const by = BigInt(count);
  const negative = units < 0n;
  const magnitude = negative ? -units : units;
  const rounded = (magnitude * 2n + by) / (by * 2n);
  return money(Number(negative ? -rounded : rounded), total.currency);
}
