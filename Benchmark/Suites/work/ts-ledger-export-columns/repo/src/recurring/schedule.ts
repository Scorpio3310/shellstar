import type { NewLine } from "../invoices/validation.ts";

export type RecurringInterval = "monthly" | "quarterly" | "yearly";

export const RECURRING_INTERVALS: readonly RecurringInterval[] = ["monthly", "quarterly", "yearly"];

/**
 * An invoice that repeats: the same lines for the same customer every month, quarter or year, such as a
 * retainer or a hosting plan. `run` makes the invoices that are due.
 */
export interface RecurringSchedule {
  id: string;
  customer_id: string;
  lines: NewLine[];
  memo: string | null;
  interval: RecurringInterval;
  /** The day of the month invoices are made on; a shorter month uses its last day. */
  anchor_day: number;
  next_run_on: string;
  /** No invoices after this date. */
  end_on: string | null;
  /** Finalize each invoice at once, rather than leave a draft to look over. */
  auto_finalize: boolean;
  active: boolean;
  last_invoice_id: string | null;
  created_at: string;
}

export function monthsIn(interval: RecurringInterval): number {
  return interval === "monthly" ? 1 : interval === "quarterly" ? 3 : 12;
}
