import { isIsoDate } from "../util/dates.ts";
import { invalidParameter } from "./errors.ts";

export function optionalParam(query: URLSearchParams, name: string): string | undefined {
  const value = query.get(name);
  return value === null || value === "" ? undefined : value;
}

export function optionalDateParam(query: URLSearchParams, name: string): string | undefined {
  const value = optionalParam(query, name);
  if (value !== undefined && !isIsoDate(value)) throw invalidParameter(name, `${name} must be a date, YYYY-MM-DD`);
  return value;
}

export function optionalChoice<T extends string>(query: URLSearchParams, name: string, choices: readonly T[]): T | undefined {
  const value = optionalParam(query, name);
  if (value !== undefined && !(choices as readonly string[]).includes(value)) {
    throw invalidParameter(name, `${name} must be one of ${choices.join(", ")}`);
  }
  return value as T | undefined;
}

export function booleanParam(query: URLSearchParams, name: string): boolean {
  const value = optionalParam(query, name);
  if (value === undefined) return false;
  if (value === "true" || value === "1") return true;
  if (value === "false" || value === "0") return false;
  throw invalidParameter(name, `${name} must be true or false`);
}

/** A date range from `from` and `to`; `from` may not come after `to`. */
export function dateRange(query: URLSearchParams): { from: string | null; to: string | null } {
  const from = optionalDateParam(query, "from") ?? null;
  const to = optionalDateParam(query, "to") ?? null;
  if (from !== null && to !== null && from > to) throw invalidParameter("from", "from must not be after to");
  return { from, to };
}
