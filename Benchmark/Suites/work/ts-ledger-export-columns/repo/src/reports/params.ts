import { ValidationError } from "../util/errors.ts";
import { isIsoDate } from "../util/dates.ts";
import { isSupportedCurrency } from "../money/currency.ts";
import { startOfYear } from "./periods.ts";
import { takes } from "./report.ts";
import type { ReportDefinition, ReportParams } from "./report.ts";

/** Parameters as they come from a query string or the command line: text, or absent. */
export interface RawReportParams {
  as_of?: string;
  from?: string;
  to?: string;
  customer?: string;
  currency?: string;
}

/** The longest period a report covers: ten years. Longer ones are almost always a typo in the year. */
export const MAX_PERIOD_DAYS = 3660;

function date(raw: string | undefined, field: string): string | null {
  if (raw === undefined || raw === "") return null;
  if (!isIsoDate(raw)) throw new ValidationError(`${field} must be a date, YYYY-MM-DD`, field);
  return raw;
}

/**
 * The parameters of one run of a report, checked. A parameter the report does not take is refused rather
 * than ignored, so that `?from=` on an ageing report is an error and not a report that looks filtered.
 *
 * - `as_of` defaults to today;
 * - a report over a period without `from` and `to` covers the year so far: 1 January to `as_of`;
 * - `customer` must be a customer that exists; `currency` one the ledger invoices in.
 */
export function reportParams(
  definition: ReportDefinition,
  raw: RawReportParams,
  today: string,
  customerExists: (id: string) => boolean,
): ReportParams {
  const refuse = (field: keyof RawReportParams) => {
    throw new ValidationError(`${definition.id} does not take ${field}`, field);
  };
  if (raw.as_of !== undefined && !takes(definition, "as_of") && !takes(definition, "period")) refuse("as_of");
  if ((raw.from !== undefined || raw.to !== undefined) && !takes(definition, "period")) refuse(raw.from !== undefined ? "from" : "to");
  if (raw.customer !== undefined && !takes(definition, "customer")) refuse("customer");
  if (raw.currency !== undefined && !takes(definition, "currency")) refuse("currency");

  const asOf = date(raw.as_of, "as_of") ?? today;
  let from: string | null = null;
  let to: string | null = null;
  if (takes(definition, "period")) {
    from = date(raw.from, "from");
    to = date(raw.to, "to");
    if (from === null && to === null) {
      from = startOfYear(asOf);
      to = asOf;
    } else if (from === null || to === null) {
      throw new ValidationError("A period needs both from and to", from === null ? "from" : "to");
    }
    if (from > to) throw new ValidationError("from must not be after to", "from");
    const days = (Date.parse(to) - Date.parse(from)) / 86_400_000;
    if (days > MAX_PERIOD_DAYS) throw new ValidationError("A period may be at most ten years long", "to");
  }

  let customerId: string | null = null;
  if (raw.customer !== undefined && raw.customer !== "") {
    if (!customerExists(raw.customer)) throw new ValidationError(`No such customer: ${raw.customer}`, "customer");
    customerId = raw.customer;
  }

  let currency: string | null = null;
  if (raw.currency !== undefined && raw.currency !== "") {
    const code = raw.currency.trim().toUpperCase();
    if (!isSupportedCurrency(code)) throw new ValidationError(`Unsupported currency: ${raw.currency}`, "currency");
    currency = code;
  }

  return { asOf, from, to, customerId, currency };
}
