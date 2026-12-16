import { test } from "node:test";
import assert from "node:assert/strict";
import { largerRatio, percentOf, ratio } from "../../src/reports/ratios.ts";

test("divides to one decimal by default, rounding half up", () => {
  assert.equal(ratio(2, 3), "0.7");
  assert.equal(ratio(1, 4), "0.3");
  assert.equal(ratio(1, 8), "0.1");
  assert.equal(ratio(3, 8), "0.4");
  assert.equal(ratio(10, 2), "5.0");
});

test("takes the number of decimals", () => {
  assert.equal(ratio(2, 3, 0), "1");
  assert.equal(ratio(2, 3, 3), "0.667");
  assert.equal(ratio(1, 200, 2), "0.01");
  assert.equal(ratio(1, 201, 2), "0.00");
});

test("rounds negative ratios away from zero, and never writes -0", () => {
  assert.equal(ratio(-2, 3), "-0.7");
  assert.equal(ratio(2, -3), "-0.7");
  assert.equal(ratio(-1, 100), "0.0");
});

test("has no ratio for a zero denominator", () => {
  assert.equal(ratio(5, 0), null);
  assert.equal(percentOf(5, 0), null);
});

test("is exact for amounts beyond what a float holds", () => {
  assert.equal(ratio(10n ** 20n + 1n, 10n ** 20n, 1), "1.0");
  assert.equal(ratio(10n ** 20n * 3n, 10n ** 20n * 2n, 2), "1.50");
});

test("percentages", () => {
  assert.equal(percentOf(63000, 121800), "51.7");
  assert.equal(percentOf(58800, 121800), "48.3");
  assert.equal(percentOf(1, 3), "33.3");
  assert.equal(percentOf(7, 7), "100.0");
});

test("compares ratios without dividing", () => {
  assert.equal(largerRatio(95, 1, 5, 1), true);
  assert.equal(largerRatio(1, 3, 1, 2), false);
  assert.equal(largerRatio(2, 4, 1, 2), false);
});
