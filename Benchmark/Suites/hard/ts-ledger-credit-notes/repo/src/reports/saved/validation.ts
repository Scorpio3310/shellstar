import { ValidationError } from "../../util/errors.ts";
import { isIsoDate } from "../../util/dates.ts";
import { isSupportedCurrency } from "../../money/currency.ts";
import { asInput, has, rejectUnknown, requireString } from "../../validation/fields.ts";
import type { Input } from "../../validation/fields.ts";
import { isRelativePeriod } from "../periods.ts";
import type { RelativePeriod } from "../periods.ts";
import { isReportFormat } from "../output/formats.ts";
import type { ReportFormat } from "../output/formats.ts";
import { takes } from "../report.ts";
import type { ReportDefinition } from "../report.ts";
import { MAX_SAVED_REPORT_NAME } from "./saved-report.ts";

export interface SavedReportInput {
  name: string;
  report: string;
  period: RelativePeriod | null;
  from: string | null;
  to: string | null;
  as_of: string | null;
  customer_id: string | null;
  currency: string | null;
  format: ReportFormat;
}

const FIELDS = ["name", "report", "period", "from", "to", "as_of", "customer", "currency", "format"];

function optionalDate(input: Input, field: string): string | null {
  if (!has(input, field) || input[field] === null) return null;
  const value = input[field];
  if (typeof value !== "string" || !isIsoDate(value)) throw new ValidationError(`${field} must be a date, YYYY-MM-DD`, field);
  return value;
}

function optionalText(input: Input, field: string): string | null {
  if (!has(input, field) || input[field] === null) return null;
  const value = input[field];
  if (typeof value !== "string" || value.trim() === "") throw new ValidationError(`${field} must be a string`, field);
  return value.trim();
}

/**
 * Checks a saved report against its report: the parameters must be ones the report takes, a period is
 * either relative or both dates, and the customer must exist.
 */
export function checkSavedReport(input: SavedReportInput, definition: ReportDefinition, customerExists: (id: string) => boolean): SavedReportInput {
  const period = takes(definition, "period");
  if (!period && (input.period !== null || input.from !== null || input.to !== null)) {
    throw new ValidationError(`${definition.id} does not take a period`, input.period !== null ? "period" : "from");
  }
  if (input.period !== null && (input.from !== null || input.to !== null)) {
    throw new ValidationError("Give a period or from and to, not both", "period");
  }
  if ((input.from === null) !== (input.to === null)) throw new ValidationError("A period needs both from and to", input.from === null ? "from" : "to");
  if (input.from !== null && input.to !== null && input.from > input.to) throw new ValidationError("from must not be after to", "from");
  if (input.as_of !== null && !takes(definition, "as_of") && !period) throw new ValidationError(`${definition.id} does not take as_of`, "as_of");
  if (input.customer_id !== null) {
    if (!takes(definition, "customer")) throw new ValidationError(`${definition.id} does not take customer`, "customer");
    if (!customerExists(input.customer_id)) throw new ValidationError(`No such customer: ${input.customer_id}`, "customer");
  }
  if (input.currency !== null && !takes(definition, "currency")) throw new ValidationError(`${definition.id} does not take currency`, "currency");
  return input;
}

/**
 * The fields of a saved report from a request body: all of them for a new one, or the ones to change laid
 * over `base`. Whether they suit the report is checked by `checkSavedReport`.
 */
export function parseSavedReport(body: unknown, base: SavedReportInput | null = null): SavedReportInput {
  const input = asInput(body);
  rejectUnknown(input, FIELDS);
  const merged: SavedReportInput = base
    ? { ...base }
    : { name: "", report: "", period: null, from: null, to: null, as_of: null, customer_id: null, currency: null, format: "json" };
  if (base === null || has(input, "name")) {
    merged.name = requireString(input, "name", MAX_SAVED_REPORT_NAME);
  }
  if (base === null) {
    merged.report = requireString(input, "report", 60);
  } else if (has(input, "report")) {
    throw new ValidationError("A saved report's report cannot be changed; save a new one", "report");
  }
  if (has(input, "period")) {
    const value = input.period;
    if (value === null) merged.period = null;
    else if (typeof value === "string" && isRelativePeriod(value)) merged.period = value;
    else throw new ValidationError("period must be this_month, last_month, this_quarter, last_quarter, this_year or last_year", "period");
    if (value !== null) {
      merged.from = null;
      merged.to = null;
    }
  }
  if (has(input, "from") || has(input, "to")) {
    merged.from = optionalDate(input, "from");
    merged.to = optionalDate(input, "to");
    if (!has(input, "period")) merged.period = null;
  }
  if (has(input, "as_of")) merged.as_of = optionalDate(input, "as_of");
  if (has(input, "customer")) merged.customer_id = optionalText(input, "customer");
  if (has(input, "currency")) {
    const code = optionalText(input, "currency")?.toUpperCase() ?? null;
    if (code !== null && !isSupportedCurrency(code)) throw new ValidationError(`Unsupported currency: ${String(input.currency)}`, "currency");
    merged.currency = code;
  }
  if (has(input, "format")) {
    const value = input.format;
    if (typeof value !== "string" || !isReportFormat(value)) throw new ValidationError("format must be json, csv, text or html", "format");
    merged.format = value;
  }
  return merged;
}
