import { test } from "node:test";
import assert from "node:assert/strict";
import { currency, isSupportedCurrency, supportedCurrencies, UnsupportedCurrencyError } from "../../src/money/currency.ts";

test("knows the currencies the ledger invoices in", () => {
  for (const code of ["USD", "EUR", "GBP", "CHF", "SEK", "NOK", "DKK", "PLN", "CZK", "JPY", "KWD"]) {
    assert.ok(isSupportedCurrency(code), code);
  }
  assert.equal(supportedCurrencies().length, 11);
});

test("codes are upper case ISO codes", () => {
  assert.equal(isSupportedCurrency("usd"), false);
  assert.equal(isSupportedCurrency("XBT"), false);
  assert.equal(isSupportedCurrency(""), false);
});

test("describes a currency by its code", () => {
  assert.equal(currency("EUR").name, "Euro");
  assert.equal(currency("GBP").code, "GBP");
});

test("an unknown code is an error that names it", () => {
  assert.throws(() => currency("ZZZ"), (error: unknown) => error instanceof UnsupportedCurrencyError && error.code === "ZZZ");
});
