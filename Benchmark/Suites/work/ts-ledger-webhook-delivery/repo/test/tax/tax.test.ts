import { test } from "node:test";
import assert from "node:assert/strict";
import { describeRate, taxFactor, taxFor } from "../../src/tax/tax.ts";
import { money } from "../../src/money/money.ts";
import { toPlainString } from "../../src/money/decimal.ts";
import type { TaxRate } from "../../src/tax/tax-rate.ts";

function rate(percent: string, name = "VAT"): TaxRate {
  return { id: "txr_1", name, percent, country: null, active: true, created_at: "2026-01-01T00:00:00.000Z" };
}

test("turns a percent into a factor", () => {
  assert.equal(toPlainString(taxFactor(rate("20"))), "0.20");
  assert.equal(toPlainString(taxFactor(rate("8.875"))), "0.08875");
});

test("works out tax per line, rounding half up to the cent", () => {
  assert.equal(taxFor(money(1999, "GBP"), rate("20")).minor, 400);
  assert.equal(taxFor(money(17500, "USD"), rate("8.875")).minor, 1553);
  assert.equal(taxFor(money(10, "USD"), rate("5")).minor, 1);
});

test("no rate is no tax", () => {
  assert.deepEqual(taxFor(money(1999, "EUR"), null), { minor: 0, currency: "EUR" });
});

test("describes a rate once", () => {
  assert.equal(describeRate(rate("20")), "VAT 20%");
  assert.equal(describeRate(rate("19", "MwSt 19%")), "MwSt 19%");
});
