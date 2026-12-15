import { ValidationError } from "../../util/errors.ts";
import { asInput, has, rejectUnknown, requireOneOf, requireString } from "../../validation/fields.ts";
import type { Input } from "../../validation/fields.ts";
import { REPORT_FORMATS } from "../output/formats.ts";
import type { ReportFormat } from "../output/formats.ts";
import { FREQUENCIES, LAST_MONTH_DAY, MAX_RECIPIENTS } from "./subscription.ts";
import type { Frequency } from "./subscription.ts";

export interface SubscriptionInput {
  saved_report_id: string;
  recipients: string[];
  frequency: Frequency;
  weekday: number | null;
  month_day: number | null;
  format: ReportFormat;
  active: boolean;
}

const FIELDS = ["saved_report", "recipients", "frequency", "weekday", "month_day", "format", "active"];

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function recipients(input: Input): string[] {
  const value = input.recipients;
  if (!Array.isArray(value) || value.length === 0) throw new ValidationError("recipients must be a list of email addresses", "recipients");
  const seen: string[] = [];
  for (const item of value) {
    if (typeof item !== "string" || !EMAIL.test(item.trim())) throw new ValidationError(`recipients: ${JSON.stringify(item)} is not an email address`, "recipients");
    const email = item.trim();
    if (!seen.some((other) => other.toLowerCase() === email.toLowerCase())) seen.push(email);
  }
  if (seen.length > MAX_RECIPIENTS) throw new ValidationError(`recipients may have at most ${MAX_RECIPIENTS} addresses`, "recipients");
  return seen;
}

function wholeNumber(input: Input, field: string, min: number, max: number): number | null {
  if (!has(input, field) || input[field] === null) return null;
  const value = input[field];
  if (typeof value !== "number" || !Number.isInteger(value) || value < min || value > max) {
    throw new ValidationError(`${field} must be a whole number from ${min} to ${max}`, field);
  }
  return value;
}

/**
 * Reads a subscription from a request body. With `base`, the body is a change to it and every field may
 * be left out; without, `saved_report`, `recipients` and `frequency` are required. A weekly subscription
 * needs a `weekday` (1 Monday to 7 Sunday), a monthly one a `month_day` (1 to 28), and the other kinds
 * take neither.
 */
export function parseSubscription(body: unknown, base?: SubscriptionInput): SubscriptionInput {
  const input = asInput(body);
  rejectUnknown(input, FIELDS);
  if (base !== undefined && has(input, "saved_report")) throw new ValidationError("A subscription's saved report cannot change", "saved_report");
  const frequency = base === undefined || has(input, "frequency") ? requireOneOf(input, "frequency", FREQUENCIES) : base.frequency;
  const changedKind = base !== undefined && frequency !== base.frequency;
  const result: SubscriptionInput = {
    saved_report_id: base === undefined ? requireString(input, "saved_report", 40) : base.saved_report_id,
    recipients: base === undefined || has(input, "recipients") ? recipients(input) : base.recipients,
    frequency,
    weekday: has(input, "weekday") ? wholeNumber(input, "weekday", 1, 7) : changedKind ? null : (base?.weekday ?? null),
    month_day: has(input, "month_day") ? wholeNumber(input, "month_day", 1, LAST_MONTH_DAY) : changedKind ? null : (base?.month_day ?? null),
    format: has(input, "format") ? requireOneOf(input, "format", REPORT_FORMATS) : (base?.format ?? "csv"),
    active: base?.active ?? true,
  };
  if (has(input, "active")) {
    if (typeof input.active !== "boolean") throw new ValidationError("active must be true or false", "active");
    result.active = input.active;
  }
  if (frequency === "weekly" && result.weekday === null) throw new ValidationError("A weekly subscription needs a weekday, 1 (Monday) to 7", "weekday");
  if (frequency !== "weekly" && result.weekday !== null) throw new ValidationError(`A ${frequency} subscription takes no weekday`, "weekday");
  if (frequency === "monthly" && result.month_day === null) throw new ValidationError(`A monthly subscription needs a month_day, 1 to ${LAST_MONTH_DAY}`, "month_day");
  if (frequency !== "monthly" && result.month_day !== null) throw new ValidationError(`A ${frequency} subscription takes no month_day`, "month_day");
  return result;
}
