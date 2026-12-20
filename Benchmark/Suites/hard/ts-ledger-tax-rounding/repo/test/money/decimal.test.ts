import { test } from "node:test";
import assert from "node:assert/strict";
import {
  add,
  compare,
  isDecimalText,
  multiply,
  normalize,
  parseDecimal,
  rescale,
  roundHalfUp,
  shift,
  subtract,
  toPlainString,
} from "../../src/money/decimal.ts";

test("reads plain decimal text", () => {
  assert.deepEqual(parseDecimal("12.345"), { units: 12345n, scale: 3 });
  assert.deepEqual(parseDecimal("-0.5"), { units: -5n, scale: 1 });
  assert.deepEqual(parseDecimal("7"), { units: 7n, scale: 0 });
  assert.deepEqual(parseDecimal(" 3.10 "), { units: 310n, scale: 2 });
});

test("refuses what is not plain decimal text", () => {
  for (const text of ["", "1e5", "1,000", "1.2.3", ".5", "5.", "abc", "NaN", "0x10", "1.0000000000001"]) {
    assert.throws(() => parseDecimal(text), RangeError, text);
    assert.equal(isDecimalText(text), false, text);
  }
});

test("adds and subtracts without floats", () => {
  assert.equal(toPlainString(add(parseDecimal("0.1"), parseDecimal("0.2"))), "0.3");
  assert.equal(toPlainString(subtract(parseDecimal("1"), parseDecimal("0.01"))), "0.99");
  assert.equal(toPlainString(add(parseDecimal("-2.5"), parseDecimal("2.25"))), "-0.25");
});

test("multiplies exactly, adding the scales", () => {
  const product = multiply(parseDecimal("2.5"), parseDecimal("140.00"));
  assert.deepEqual(product, { units: 350000n, scale: 3 });
  assert.equal(toPlainString(normalize(product)), "350");
});

test("rounds half up, away from zero", () => {
  assert.equal(roundHalfUp(parseDecimal("1.005"), 2), 101n);
  assert.equal(roundHalfUp(parseDecimal("1.004"), 2), 100n);
  assert.equal(roundHalfUp(parseDecimal("2.345"), 2), 235n);
  assert.equal(roundHalfUp(parseDecimal("-1.005"), 2), -101n);
  assert.equal(roundHalfUp(parseDecimal("0.5"), 0), 1n);
  assert.equal(roundHalfUp(parseDecimal("1.5"), 0), 2n);
  assert.equal(roundHalfUp(parseDecimal("2.5"), 0), 3n);
});

test("rounding to more digits than the value has adds zeros", () => {
  assert.equal(roundHalfUp(parseDecimal("1.5"), 3), 1500n);
  assert.equal(roundHalfUp(parseDecimal("12"), 2), 1200n);
});

test("rescales up only", () => {
  assert.deepEqual(rescale(parseDecimal("1.5"), 3), { units: 1500n, scale: 3 });
  assert.throws(() => rescale(parseDecimal("1.55"), 1), RangeError);
});

test("shifts the decimal point", () => {
  assert.equal(toPlainString(shift(parseDecimal("7.5"), 2)), "0.075");
  assert.equal(toPlainString(shift(parseDecimal("20"), 2)), "0.20");
});

test("compares across scales", () => {
  assert.equal(compare(parseDecimal("1.50"), parseDecimal("1.5")), 0);
  assert.equal(compare(parseDecimal("1.49"), parseDecimal("1.5")), -1);
  assert.equal(compare(parseDecimal("-1"), parseDecimal("-2")), 1);
});

test("prints with the scale it has", () => {
  assert.equal(toPlainString({ units: -5n, scale: 2 }), "-0.05");
  assert.equal(toPlainString({ units: 120n, scale: 2 }), "1.20");
  assert.equal(toPlainString({ units: 0n, scale: 0 }), "0");
  assert.equal(toPlainString(normalize(parseDecimal("3.000"))), "3");
});
