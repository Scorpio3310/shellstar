/**
 * The currencies the ledger invoices in, by ISO 4217 code. A customer's currency must be one of these,
 * and so must every invoice's.
 */
export interface Currency {
  readonly code: string;
  readonly name: string;
}

const CURRENCIES: readonly Currency[] = [
  { code: "USD", name: "US dollar" },
  { code: "EUR", name: "Euro" },
  { code: "GBP", name: "Pound sterling" },
  { code: "CHF", name: "Swiss franc" },
  { code: "SEK", name: "Swedish krona" },
  { code: "NOK", name: "Norwegian krone" },
  { code: "DKK", name: "Danish krone" },
  { code: "PLN", name: "Polish złoty" },
  { code: "CZK", name: "Czech koruna" },
  { code: "JPY", name: "Japanese yen" },
  { code: "KWD", name: "Kuwaiti dinar" },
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

export function supportedCurrencies(): string[] {
  return CURRENCIES.map((currency) => currency.code);
}
