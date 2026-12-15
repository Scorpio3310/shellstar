import { test } from "node:test";
import assert from "node:assert/strict";
import { formatMoney, formatPlain, formatQuantity, formatUnitPrice, isKnownLocale } from "../../src/money/format.ts";
import { money } from "../../src/money/money.ts";

// Intl puts narrow or plain no-break spaces between number and symbol in some locales.
const spaces = (text: string) => text.replace(/[\u00a0\u202f]/g, " ");

test("formats in the customer's locale", () => {
  assert.equal(formatMoney(money(123450, "USD"), "en-US"), "$1,234.50");
  assert.equal(spaces(formatMoney(money(123450, "EUR"), "de-DE")), "1.234,50 €");
  assert.equal(formatMoney(money(99, "GBP"), "en-GB"), "£0.99");
});

test("negative amounts keep their sign", () => {
  assert.equal(formatMoney(money(-2500, "USD"), "en-US"), "-$25.00");
});

test("plain amounts have no symbol", () => {
  assert.equal(formatPlain(money(123450, "USD")), "1234.50");
});

test("unit prices keep decimals finer than a cent", () => {
  assert.equal(formatUnitPrice("0.125", "USD", "en-US"), "$0.125");
  assert.equal(formatUnitPrice("140", "USD", "en-US"), "$140.00");
  assert.equal(formatUnitPrice("49.9", "USD", "en-US"), "$49.90");
});

test("quantities lose trailing zeros", () => {
  assert.equal(formatQuantity("2.50", "en-US"), "2.5");
  assert.equal(formatQuantity("1200", "en-US"), "1,200");
  assert.equal(formatQuantity("3", "de-DE"), "3");
});

test("tells real locales from nonsense", () => {
  assert.ok(isKnownLocale("en-US"));
  assert.ok(isKnownLocale("de-DE"));
  assert.equal(isKnownLocale("not a locale!"), false);
});
