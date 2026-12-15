import type { RelativePeriod } from "../periods.ts";
import type { ReportFormat } from "../output/formats.ts";

/**
 * A report with its parameters, kept under a name: "Aged debtors for Harbour, CSV" or "Last month's sales".
 * Running it runs the report as it is then, with the layout in force then; nothing of the result is kept.
 */
export interface SavedReport {
  id: string;
  name: string;
  report: string;
  /** A period relative to the day it runs, or null for the fixed `from` and `to` (or none). */
  period: RelativePeriod | null;
  from: string | null;
  to: string | null;
  /** A fixed date to age to; null for the day it runs. */
  as_of: string | null;
  customer_id: string | null;
  currency: string | null;
  format: ReportFormat;
  created_at: string;
  updated_at: string;
}

export const MAX_SAVED_REPORT_NAME = 120;
