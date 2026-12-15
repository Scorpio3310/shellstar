import { test } from "node:test";
import assert from "node:assert/strict";
import { expectOk, patch, post } from "../../helpers.ts";
import { daysOutstanding } from "../../../src/reports/definitions/dso-by-month.ts";
import { money } from "../../../src/money/money.ts";
import { report, rows, seedQuarter } from "../fixtures.ts";

test("DSO is what was owed at each month's end over the last 90 days' sales", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "dso-by-month", { from: "2026-01-01", to: "2026-03-31", currency: "GBP" });
  assert.deepEqual(
    found.map((row) => [row.month, row.receivables, row.sales_90_days, row.dso]),
    [
      ["2026-01", "360.00", "360.00", "90.0"],
      ["2026-02", "860.00", "978.00", "79.1"],
      ["2026-03", "980.00", "1218.00", "72.4"],
    ],
  );
});

test("DSO rounds half up to tenths, and has none without sales", () => {
  assert.equal(daysOutstanding(money(100, "GBP"), money(300, "GBP")), "30.0");
  assert.equal(daysOutstanding(money(1, "GBP"), money(1600, "GBP")), "0.1");
  assert.equal(daysOutstanding(money(0, "GBP"), money(1600, "GBP")), "0.0");
  assert.equal(daysOutstanding(money(500, "GBP"), money(0, "GBP")), null);
});

test("DSO has a line per month even before the first sale", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "dso-by-month", { from: "2025-12-01", to: "2026-01-31", currency: "EUR" });
  assert.deepEqual(
    found.map((row) => [row.month, row.receivables, row.dso]),
    [
      ["2025-12", "0.00", null],
      ["2026-01", "120.00", "90.0"],
    ],
  );
});

test("the price list has a line per product and currency", async () => {
  const { t, espresso, vat } = await seedQuarter();
  await expectOk(post(t, "/v1/products", { name: "Descaler", unit_label: "bottle", prices: { GBP: "4.995" } }), 201);
  const old = (await expectOk(post(t, "/v1/products", { name: "Old grinder", prices: { GBP: "80.00" }, tax_rate: vat }), 201)).body.id;
  await expectOk(patch(t, `/v1/products/${old}`, { active: false }));
  const found = await rows(t, "price-list");
  assert.deepEqual(
    found.map((row) => [row.product_name, row.currency, row.unit_price, row.unit_label, row.tax_rate_name]),
    [
      ["Descaler", "GBP", "4.995", "bottle", "(no tax)"],
      ["Espresso machine service", "EUR", "100.00", "visit", "VAT 20%"],
      ["Espresso machine service", "GBP", "90.00", "visit", "VAT 20%"],
    ],
  );
  const inEuros = await report(t, "price-list", { currency: "EUR" });
  assert.deepEqual(inEuros.body.rows.map((row: { product_name: string }) => row.product_name), ["Espresso machine service"]);
  assert.deepEqual(inEuros.body.totals, []);
  assert.equal(espresso, "prod_000001");
});

test("the price list takes no dates", async () => {
  const { t } = await seedQuarter();
  const reply = await t.app.handle({ method: "GET", url: "/v1/reports/price-list?as_of=2026-01-01", headers: { authorization: "Bearer sk_test_4f1d2c" } });
  assert.equal(reply.status, 400);
  assert.equal(JSON.parse(reply.body).error.message, "price-list does not take as_of");
});
