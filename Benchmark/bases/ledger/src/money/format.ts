import { minorDigits } from "./currency.ts";
import { normalize, parseDecimal, toPlainString } from "./decimal.ts";
import { toDecimalString } from "./money.ts";
import type { Money } from "./money.ts";

const formatters = new Map<string, Intl.NumberFormat>();

function formatter(locale: string, currency: string): Intl.NumberFormat {
  const key = `${locale}|${currency}`;
  let found = formatters.get(key);
  if (!found) {
    const digits = minorDigits(currency);
    found = new Intl.NumberFormat(locale, {
      style: "currency",
      currency,
      minimumFractionDigits: digits,
      maximumFractionDigits: digits,
    });
    formatters.set(key, found);
  }
  return found;
}

/** An amount for people, in the customer's locale: "$1,234.50", "1.234,50 €", "¥12,346". */
export function formatMoney(amount: Money, locale: string): string {
  return formatter(locale, amount.currency).format(Number(toDecimalString(amount)));
}

/** An amount for files and APIs: the plain decimal string with the currency's decimals, no symbol. */
export function formatPlain(amount: Money): string {
  return toDecimalString(amount);
}

export function isKnownLocale(locale: string): boolean {
  try {
    return Intl.NumberFormat.supportedLocalesOf([locale]).length > 0;
  } catch {
    return false;
  }
}

/**
 * A unit price, which may be finer than the currency's minor unit ($0.125 per message): at least the
 * currency's decimals, and more when the price has them.
 */
export function formatUnitPrice(text: string, currency: string, locale: string): string {
  const digits = minorDigits(currency);
  const scale = normalize(parseDecimal(text)).scale;
  return new Intl.NumberFormat(locale, {
    style: "currency",
    currency,
    minimumFractionDigits: digits,
    maximumFractionDigits: Math.max(digits, scale),
  }).format(Number(text));
}

/** A quantity as typed, without trailing zeros: "2.50" shows as "2.5". */
export function formatQuantity(text: string, locale: string): string {
  const value = normalize(parseDecimal(text));
  return new Intl.NumberFormat(locale, { maximumFractionDigits: value.scale }).format(Number(toPlainString(value)));
}
