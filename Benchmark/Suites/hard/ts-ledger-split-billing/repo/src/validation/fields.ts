import { ValidationError } from "../util/errors.ts";
import { isDecimalText, parseDecimal, sign } from "../money/decimal.ts";
import { isSupportedCurrency } from "../money/currency.ts";
import { isIsoDate } from "../util/dates.ts";
import { squish } from "../util/strings.ts";

/** A JSON object as a client sent it. Every reader below checks one field and names it when it is wrong. */
export type Input = Record<string, unknown>;

export function asInput(value: unknown, what = "body"): Input {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new ValidationError(`${what} must be a JSON object`, null);
  }
  return value as Input;
}

/** Refuses fields the endpoint does not know, so that a typo is an error and not a silent no-op. */
export function rejectUnknown(input: Input, allowed: readonly string[]): void {
  for (const key of Object.keys(input)) {
    if (!allowed.includes(key)) throw new ValidationError(`Unknown field: ${key}`, key);
  }
}

export function has(input: Input, field: string): boolean {
  return Object.prototype.hasOwnProperty.call(input, field) && input[field] !== undefined;
}

export function requireString(input: Input, field: string, max = 500): string {
  const value = input[field];
  if (typeof value !== "string") throw new ValidationError(`${field} must be a string`, field);
  const text = squish(value);
  if (text === "") throw new ValidationError(`${field} must not be empty`, field);
  if (text.length > max) throw new ValidationError(`${field} must be at most ${max} characters`, field);
  return text;
}

/** A string, null to clear it, or absent (undefined). */
export function optionalString(input: Input, field: string, max = 500): string | null | undefined {
  if (!has(input, field)) return undefined;
  if (input[field] === null) return null;
  return requireString(input, field, max);
}

export function requireEmail(input: Input, field = "email"): string {
  const text = requireString(input, field, 254);
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(text)) throw new ValidationError(`${field} is not an email address`, field);
  return text;
}

export function requireCurrency(input: Input, field = "currency"): string {
  const value = input[field];
  if (typeof value !== "string") throw new ValidationError(`${field} must be a currency code`, field);
  const code = value.trim().toUpperCase();
  if (!isSupportedCurrency(code)) throw new ValidationError(`Unsupported currency: ${value}`, field);
  return code;
}

/** A decimal number sent as a string ("2.5"), never as a JSON number: JSON numbers are floats. */
export function requireDecimal(input: Input, field: string, options: { positive?: boolean; nonNegative?: boolean } = {}): string {
  const value = input[field];
  if (typeof value !== "string" || !isDecimalText(value.trim())) {
    throw new ValidationError(`${field} must be a decimal number in a string, such as "12.50"`, field);
  }
  const text = value.trim();
  const direction = sign(parseDecimal(text));
  if (options.positive && direction <= 0) throw new ValidationError(`${field} must be more than zero`, field);
  if (options.nonNegative && direction < 0) throw new ValidationError(`${field} must not be negative`, field);
  return text;
}

export function optionalBoolean(input: Input, field: string): boolean | undefined {
  if (!has(input, field)) return undefined;
  const value = input[field];
  if (typeof value !== "boolean") throw new ValidationError(`${field} must be true or false`, field);
  return value;
}

export function optionalInteger(input: Input, field: string, min: number, max: number): number | undefined {
  if (!has(input, field)) return undefined;
  const value = input[field];
  if (typeof value !== "number" || !Number.isInteger(value) || value < min || value > max) {
    throw new ValidationError(`${field} must be a whole number from ${min} to ${max}`, field);
  }
  return value;
}

export function requireDate(input: Input, field: string): string {
  const value = input[field];
  if (typeof value !== "string" || !isIsoDate(value)) throw new ValidationError(`${field} must be a date, YYYY-MM-DD`, field);
  return value;
}

export function optionalDate(input: Input, field: string): string | undefined {
  return has(input, field) ? requireDate(input, field) : undefined;
}

export function requireOneOf<T extends string>(input: Input, field: string, choices: readonly T[]): T {
  const value = input[field];
  if (typeof value !== "string" || !(choices as readonly string[]).includes(value)) {
    throw new ValidationError(`${field} must be one of ${choices.join(", ")}`, field);
  }
  return value as T;
}

export function requireArray(input: Input, field: string, max = 200): unknown[] {
  const value = input[field];
  if (!Array.isArray(value)) throw new ValidationError(`${field} must be a list`, field);
  if (value.length > max) throw new ValidationError(`${field} may have at most ${max} entries`, field);
  return value;
}

/** Errors in nested objects name the path: `lines[2].quantity`. */
export function nested<T>(path: string, read: () => T): T {
  try {
    return read();
  } catch (error) {
    if (error instanceof ValidationError) {
      throw new ValidationError(error.message.replace(error.field ?? "\u0000", `${path}.${error.field}`), error.field ? `${path}.${error.field}` : path);
    }
    throw error;
  }
}
