/**
 * The currencies the ledger invoices in. A customer's currency must be one of these, and so must every
 * invoice's. `minorDigits` is the ISO 4217 exponent: how many decimals the currency's amounts have, and so
 * how many minor units make one major unit (100 cents, 1 yen, 1,000 fils).
 */
export interface Currency {
  readonly code: string;
  readonly name: string;
  readonly minorDigits: number;
}

const CURRENCIES: readonly Currency[] = [
  { code: "USD", name: "US dollar", minorDigits: 2 },
  { code: "EUR", name: "Euro", minorDigits: 2 },
  { code: "GBP", name: "Pound sterling", minorDigits: 2 },
  { code: "CHF", name: "Swiss franc", minorDigits: 2 },
  { code: "SEK", name: "Swedish krona", minorDigits: 2 },
  { code: "NOK", name: "Norwegian krone", minorDigits: 2 },
  { code: "DKK", name: "Danish krone", minorDigits: 2 },
  { code: "PLN", name: "Polish złoty", minorDigits: 2 },
  { code: "CZK", name: "Czech koruna", minorDigits: 2 },
  { code: "JPY", name: "Japanese yen", minorDigits: 0 },
  { code: "KWD", name: "Kuwaiti dinar", minorDigits: 3 },
];

const BY_CODE = new Map(CURRENCIES.map((currency) => [currency.code, currency]));

export class UnsupportedCurrencyError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(`Unsupported currency: ${code}`);
    this.name = "UnsupportedCurrencyError";
    this.code = code;
  }
}

export function isSupportedCurrency(code: string): boolean {
  return BY_CODE.has(code);
}

export function currency(code: string): Currency {
  const found = BY_CODE.get(code);
  if (!found) throw new UnsupportedCurrencyError(code);
  return found;
}

export function minorDigits(code: string): number {
  return currency(code).minorDigits;
}

export function supportedCurrencies(): string[] {
  return CURRENCIES.map((currency) => currency.code);
}
