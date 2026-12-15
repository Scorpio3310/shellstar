import * as dec from "./decimal.ts";
import type { Decimal } from "./decimal.ts";
import { currency as currencyInfo } from "./currency.ts";

/**
 * An amount of one currency, held as a whole number of the currency's minor unit: cents for USD, yen for
 * JPY (which has no smaller unit), fils for KWD (a thousandth of a dinar). Totals are computed on these
 * integers; decimals only appear at the edges, when reading what a client sent and when showing an amount.
 */
export interface Money {
  readonly minor: number;
  readonly currency: string;
}

const exponents = new Map<string, number>();

/**
 * The currency's ISO 4217 exponent: how many decimals its amounts have. Node's ICU data carries the
 * ISO table, so it is read from there rather than kept by hand.
 */
export function currencyExponent(currency: string): number {
  let exponent = exponents.get(currency);
  if (exponent === undefined) {
    currencyInfo(currency);
    exponent = new Intl.NumberFormat("en", { style: "currency", currency }).resolvedOptions().maximumFractionDigits ?? 2;
    exponents.set(currency, exponent);
  }
  return exponent;
}

export class CurrencyMismatchError extends Error {
  constructor(a: string, b: string) {
    super(`Cannot combine ${a} with ${b}`);
    this.name = "CurrencyMismatchError";
  }
}

export function money(minor: number, currency: string): Money {
  if (!Number.isSafeInteger(minor)) throw new RangeError(`not a whole number of minor units: ${minor}`);
  currencyInfo(currency);
  return { minor, currency };
}

export function zero(currency: string): Money {
  return money(0, currency);
}

function fromUnits(units: bigint, currency: string): Money {
  if (units > BigInt(Number.MAX_SAFE_INTEGER) || units < BigInt(Number.MIN_SAFE_INTEGER)) {
    throw new RangeError(`amount out of range: ${units} minor units of ${currency}`);
  }
  return money(Number(units), currency);
}

/**
 * A decimal amount in the major unit, rounded half-up to the minor unit: 1.005 USD is 101 cents, 0.5 JPY
 * is 1 yen, 0.0005 KWD is 1 fils.
 */
export function fromDecimal(value: Decimal | string, currency: string): Money {
  const amount = typeof value === "string" ? dec.parseDecimal(value) : value;
  return fromUnits(dec.roundHalfUp(amount, currencyExponent(currency)), currency);
}

/**
 * An amount a client typed, such as a payment: it may not be finer than the minor unit.
 * Throws RangeError for text that is not an amount of this currency.
 */
export function parseAmount(text: string, currency: string): Money {
  const amount = dec.parseDecimal(text);
  const exponent = currencyExponent(currency);
  if (dec.normalize(amount).scale > exponent) {
    throw new RangeError(`${currency} amounts have at most ${exponent} decimals: ${text}`);
  }
  return fromUnits(dec.rescale(dec.normalize(amount), exponent).units, currency);
}

export function toDecimal(amount: Money): Decimal {
  return dec.decimal(BigInt(amount.minor), currencyExponent(amount.currency));
}

/** The amount in the major unit, with the currency's decimals: "12.50", "12346" (JPY), "12.346" (KWD). */
export function toDecimalString(amount: Money): string {
  return dec.toPlainString(toDecimal(amount));
}

function same(a: Money, b: Money): void {
  if (a.currency !== b.currency) throw new CurrencyMismatchError(a.currency, b.currency);
}

export function add(a: Money, b: Money): Money {
  same(a, b);
  return money(a.minor + b.minor, a.currency);
}

export function subtract(a: Money, b: Money): Money {
  same(a, b);
  return money(a.minor - b.minor, a.currency);
}

export function negate(amount: Money): Money {
  return money(-amount.minor, amount.currency);
}

export function sum(amounts: Iterable<Money>, currency: string): Money {
  let total = zero(currency);
  for (const amount of amounts) total = add(total, amount);
  return total;
}

/** The amount times a factor, rounded half-up to the minor unit: a tax of 7.5% is `multiply(net, "0.075")`. */
export function multiply(amount: Money, factor: Decimal | string): Money {
  const by = typeof factor === "string" ? dec.parseDecimal(factor) : factor;
  const product = dec.multiply(dec.decimal(BigInt(amount.minor), 0), by);
  return fromUnits(dec.roundHalfUp(product, 0), amount.currency);
}

export function compare(a: Money, b: Money): number {
  same(a, b);
  return a.minor < b.minor ? -1 : a.minor > b.minor ? 1 : 0;
}

export function isZero(amount: Money): boolean {
  return amount.minor === 0;
}

export function isNegative(amount: Money): boolean {
  return amount.minor < 0;
}

export function isPositive(amount: Money): boolean {
  return amount.minor > 0;
}

export function equals(a: Money, b: Money): boolean {
  return a.currency === b.currency && a.minor === b.minor;
}

export function min(a: Money, b: Money): Money {
  return compare(a, b) <= 0 ? a : b;
}

/**
 * Splits an amount into parts proportional to `weights`, without losing or inventing a minor unit: the
 * remainder goes, one unit each, to the parts that lost most to rounding down (largest remainder), and among
 * equals to the earliest. 100 split 1:1:1 is 34, 33, 33.
 */
export function allocate(amount: Money, weights: readonly number[]): Money[] {
  if (weights.length === 0) throw new RangeError("nothing to allocate to");
  if (weights.some((weight) => !Number.isSafeInteger(weight) || weight < 0)) {
    throw new RangeError("weights must be whole numbers, zero or more");
  }
  const total = weights.reduce((a, b) => a + b, 0);
  if (total === 0) throw new RangeError("weights must not all be zero");
  const whole = BigInt(amount.minor);
  const bigTotal = BigInt(total);
  const parts = weights.map((weight) => (whole * BigInt(weight)) / bigTotal);
  const remainders = weights.map((weight, index) => ({
    index,
    rest: (whole * BigInt(weight)) % bigTotal,
  }));
  let left = whole - parts.reduce((a, b) => a + b, 0n);
  const step = left >= 0n ? 1n : -1n;
  remainders.sort((a, b) => {
    const x = step > 0n ? b.rest - a.rest : a.rest - b.rest;
    return x > 0n ? 1 : x < 0n ? -1 : a.index - b.index;
  });
  for (const { index } of remainders) {
    if (left === 0n) break;
    if (weights[index] === 0) continue;
    parts[index] += step;
    left -= step;
  }
  return parts.map((part) => fromUnits(part, amount.currency));
}
