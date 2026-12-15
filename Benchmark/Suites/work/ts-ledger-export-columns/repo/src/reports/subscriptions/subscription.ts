import { addDays, addMonths, parseIsoDate } from "../../util/dates.ts";
import type { ReportFormat } from "../output/formats.ts";

/** How often a subscription sends its report. */
export type Frequency = "daily" | "weekly" | "monthly";

export const FREQUENCIES: readonly Frequency[] = ["daily", "weekly", "monthly"];

/** Monthly subscriptions run on a day every month has. */
export const LAST_MONTH_DAY = 28;

/** At most this many people get each report. */
export const MAX_RECIPIENTS = 10;

/**
 * A saved report sent to people on a schedule. `ledger report deliver` (or `POST
 * /v1/report_subscriptions/deliver`), run from cron, makes a delivery for each recipient of every
 * subscription that is due; something else sends them, as with the outbox.
 */
export interface ReportSubscription {
  id: string;
  saved_report_id: string;
  recipients: string[];
  frequency: Frequency;
  /** For weekly ones: 1 for Monday to 7 for Sunday. */
  weekday: number | null;
  /** For monthly ones: 1 to 28. */
  month_day: number | null;
  format: ReportFormat;
  active: boolean;
  /** The next day it is due. A run that was missed is made once, the next time deliveries run. */
  next_run_on: string;
  last_run_on: string | null;
  created_at: string;
  updated_at: string;
}

/** The part of a subscription that says when it runs. */
export interface ScheduleRule {
  frequency: Frequency;
  weekday: number | null;
  month_day: number | null;
}

/** ISO weekday of a date: 1 for Monday to 7 for Sunday. */
export function isoWeekday(isoDate: string): number {
  const day = parseIsoDate(isoDate).getUTCDay();
  return day === 0 ? 7 : day;
}

/** The first day on or after `from` that the rule falls on. */
export function firstRunOn(rule: ScheduleRule, from: string): string {
  switch (rule.frequency) {
    case "daily":
      return from;
    case "weekly": {
      const wanted = rule.weekday ?? 1;
      return addDays(from, (wanted - isoWeekday(from) + 7) % 7);
    }
    case "monthly": {
      const wanted = rule.month_day ?? 1;
      const thisMonth = `${from.slice(0, 8)}${String(wanted).padStart(2, "0")}`;
      return thisMonth >= from ? thisMonth : addMonths(thisMonth, 1, wanted);
    }
  }
}

/** The run after the one on `date`: the next day the rule falls on after it. */
export function nextRunAfter(rule: ScheduleRule, date: string): string {
  return firstRunOn(rule, addDays(date, 1));
}
