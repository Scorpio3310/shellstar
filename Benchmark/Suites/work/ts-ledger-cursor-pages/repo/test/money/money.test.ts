import { test } from "node:test";
import assert from "node:assert/strict";
import {
  add,
  compare,
  CurrencyMismatchError,
  fromDecimal,
  equals,
  isNegative,
  isPositive,
  isZero,
  min,
  negate,
  money,
  multiply,
  parseAmount,
  subtract,
  sum,
  toDecimalString,
  zero,
} from "../../src/money/money.ts";

test("keeps amounts as whole minor units", () => {
  assert.deepEqual(money(1250, "USD"), { minor: 1250, currency: "USD" });
  assert.throws(() => money(12.5, "USD"), RangeError);
  assert.throws(() => money(1, "XXX"), /Unsupported currency/);
});

test("reads decimal amounts, rounding half up to the cent", () => {
  assert.equal(fromDecimal("12.345", "USD").minor, 1235);
  assert.equal(fromDecimal("12.344", "EUR").minor, 1234);
  assert.equal(fromDecimal("1.005", "GBP").minor, 101);
  assert.equal(fromDecimal("0.005", "CHF").minor, 1);
  assert.equal(fromDecimal("-0.005", "USD").minor, -1);
});

test("prints amounts with the currency's decimals", () => {
  assert.equal(toDecimalString(money(1250, "USD")), "12.50");
  assert.equal(toDecimalString(money(5, "EUR")), "0.05");
  assert.equal(toDecimalString(money(-199, "GBP")), "-1.99");
  assert.equal(toDecimalString(zero("SEK")), "0.00");
});

test("a typed amount may not be finer than the currency", () => {
  assert.equal(parseAmount("12.50", "USD").minor, 1250);
  assert.equal(parseAmount("12.5", "USD").minor, 1250);
  assert.equal(parseAmount("12", "USD").minor, 1200);
  assert.equal(parseAmount("12.500", "USD").minor, 1250);
  assert.throws(() => parseAmount("12.505", "USD"), /at most 2 decimals/);
  assert.throws(() => parseAmount("twelve", "USD"), RangeError);
});

test("adds, subtracts and sums within one currency", () => {
  assert.equal(add(money(150, "USD"), money(275, "USD")).minor, 425);
  assert.equal(subtract(money(150, "USD"), money(275, "USD")).minor, -125);
  assert.ok(isNegative(subtract(money(150, "USD"), money(275, "USD"))));
  assert.equal(sum([money(1, "EUR"), money(2, "EUR"), money(3, "EUR")], "EUR").minor, 6);
  assert.equal(sum([], "EUR").minor, 0);
});

test("refuses to mix currencies", () => {
  assert.throws(() => add(money(1, "USD"), money(1, "EUR")), CurrencyMismatchError);
  assert.throws(() => compare(money(1, "USD"), money(1, "GBP")), CurrencyMismatchError);
  assert.throws(() => sum([money(1, "USD")], "EUR"), CurrencyMismatchError);
});

test("multiplies by a decimal factor, rounding half up", () => {
  assert.equal(multiply(money(1999, "USD"), "0.2").minor, 400);
  assert.equal(multiply(money(1000, "USD"), "0.08875").minor, 89);
  assert.equal(multiply(money(10, "USD"), "0.05").minor, 1);
  assert.equal(multiply(money(10, "USD"), "0.04").minor, 0);
});

test("compares amounts", () => {
  assert.equal(compare(money(1, "USD"), money(2, "USD")), -1);
  assert.equal(compare(money(2, "USD"), money(2, "USD")), 0);
  assert.equal(compare(money(3, "USD"), money(2, "USD")), 1);
});

test("knows the sign of an amount", () => {
  const owed = money(-250, "USD");
  assert.equal(isNegative(owed), true);
  assert.equal(isPositive(negate(owed)), true);
  assert.equal(isZero(zero("EUR")), true);
  assert.equal(isZero(money(1, "EUR")), false);
  assert.equal(isZero(negate(zero("GBP"))), true);
});

test("equal amounts are the same number of the same currency", () => {
  assert.equal(equals(money(100, "USD"), money(100, "USD")), true);
  assert.equal(equals(money(100, "USD"), money(100, "EUR")), false);
  assert.equal(equals(money(100, "USD"), money(101, "USD")), false);
});

test("the smaller of two amounts", () => {
  assert.deepEqual(min(money(500, "GBP"), money(499, "GBP")), money(499, "GBP"));
  assert.throws(() => min(money(1, "GBP"), money(1, "USD")), CurrencyMismatchError);
});

test("refuses amounts that are not whole minor units or in no known currency", () => {
  assert.throws(() => money(1.5, "USD"), RangeError);
  assert.throws(() => money(Number.MAX_SAFE_INTEGER + 2, "USD"), RangeError);
  assert.throws(() => money(1, "XYZ"), /Unsupported currency/);
});
