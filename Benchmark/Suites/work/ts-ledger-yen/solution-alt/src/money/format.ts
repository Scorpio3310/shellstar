import { normalize, parseDecimal, toPlainString } from "./decimal.ts";
import { currencyExponent, toDecimalString } from "./money.ts";
import type { Money } from "./money.ts";

const formatters = new Map<string, Intl.NumberFormat>();

function formatter(locale: string, currency: string): Intl.NumberFormat {
  const key = `${locale}|${currency}`;
  let found = formatters.get(key);
  if (!found) {
    // Intl's defaults are the currency's own decimals: "$12.50", "¥12,346", "KWD 12.346".
    found = new Intl.NumberFormat(locale, { style: "currency", currency });
    formatters.set(key, found);
  }
  return found;
}

/** An amount for people, in the customer's locale: "$1,234.50", "1.234,50 €", "¥12,346". */
export function formatMoney(amount: Money, locale: string): string {
  return formatter(locale, amount.currency).format(Number(toDecimalString(amount)));
}

/** An amount for files and APIs: the plain decimal string, no symbol. */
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
  const scale = normalize(parseDecimal(text)).scale;
  const exponent = currencyExponent(currency);
  return new Intl.NumberFormat(locale, {
    style: "currency",
    currency,
    minimumFractionDigits: exponent,
    maximumFractionDigits: Math.max(exponent, scale),
  }).format(Number(text));
}

/** A quantity as typed, without trailing zeros: "2.50" shows as "2.5". */
export function formatQuantity(text: string, locale: string): string {
  const value = normalize(parseDecimal(text));
  return new Intl.NumberFormat(locale, { maximumFractionDigits: value.scale }).format(Number(toPlainString(value)));
}
