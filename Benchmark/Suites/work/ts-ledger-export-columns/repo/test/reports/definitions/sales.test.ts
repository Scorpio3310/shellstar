import { test } from "node:test";
import assert from "node:assert/strict";
import { putLayout, report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("sums sales per customer, the largest first within each currency", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "sales-by-customer", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.currency, row.invoices, row.subtotal, row.tax, row.total]),
    [
      ["Café Lumière", "EUR", 2, "300.00", "60.00", "360.00"],
      ["Harbour Coffee", "GBP", 3, "530.00", "100.00", "630.00"],
      ["Atlas Freight", "GBP", 2, "490.00", "98.00", "588.00"],
    ],
  );
});

test("void invoices are not sales; uncollectible ones are", async () => {
  const { t, atlas, lumiere } = await seedQuarter();
  const forAtlas = await rows(t, "sales-by-customer", { ...QUARTER, customer: atlas });
  assert.deepEqual(forAtlas.map((row) => row.invoices), [2]);
  const forLumiere = await rows(t, "sales-by-customer", { ...QUARTER, customer: lumiere });
  assert.deepEqual(forLumiere.map((row) => row.total), ["360.00"]);
});

test("the average invoice is rounded half up", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "sales-by-customer", "default", { columns: ["customer_name", "average_invoice"] });
  const found = await rows(t, "sales-by-customer", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.average_invoice]),
    [
      ["Café Lumière", "180.00"],
      ["Harbour Coffee", "210.00"],
      ["Atlas Freight", "294.00"],
    ],
  );
});

test("a period covers the days it names and no others", async () => {
  const { t } = await seedQuarter();
  const february = await rows(t, "sales-by-customer", { from: "2026-02-10", to: "2026-02-14" });
  assert.deepEqual(
    february.map((row) => [row.customer_name, row.invoices, row.total]),
    [
      ["Atlas Freight", 1, "480.00"],
      ["Harbour Coffee", 1, "30.00"],
    ],
  );
});

test("without dates a period report covers the year so far", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "sales-by-customer");
  assert.equal(reply.body.from, "2026-01-01");
  assert.equal(reply.body.to, "2026-03-31");
  assert.equal(reply.body.rows.length, 3);
});

test("sums sales per product, with lines typed in by hand last", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "sales-by-product", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.product_name, row.currency, row.lines, row.quantity, row.net]),
    [
      ["Espresso machine service", "EUR", 2, "3", "300.00"],
      ["Espresso machine service", "GBP", 1, "1", "90.00"],
      ["(no product)", "GBP", 4, "7", "930.00"],
    ],
  );
});

test("a product row can show the product's id, unit and tax", async () => {
  const { t, espresso } = await seedQuarter();
  await putLayout(t, "sales-by-product", "default", { columns: ["product_id", "product_name", "unit_label", "tax"], hidden: ["lines", "quantity"] });
  const found = await rows(t, "sales-by-product", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(found, [
    { product_id: espresso, product_name: "Espresso machine service", unit_label: "visit", tax: "18.00", currency: "GBP", net: "90.00" },
    { product_id: null, product_name: "(no product)", unit_label: null, tax: "180.00", currency: "GBP", net: "930.00" },
  ]);
});

test("sums tax per rate and currency, untaxed lines last", async () => {
  const { t, vat } = await seedQuarter();
  const found = await rows(t, "tax-summary", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.tax_rate_name, row.percent, row.currency, row.taxable, row.tax]),
    [
      ["VAT 20%", "20", "EUR", "300.00", "60.00"],
      ["VAT 20%", "20", "GBP", "990.00", "198.00"],
      ["(no tax)", "0", "GBP", "30.00", "0.00"],
    ],
  );
  await putLayout(t, "tax-summary", "default", { columns: ["tax_rate_id", "country", "invoices"] });
  const detailed = await rows(t, "tax-summary", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(
    detailed.map((row) => [row.tax_rate_id, row.country, row.invoices]),
    [
      [vat, "GB", 4],
      [null, null, 1],
    ],
  );
});

test("the tax summary's totals are the tax return's boxes", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "tax-summary", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(reply.body.totals, [{ currency: "GBP", rows: 2, values: { tax_rate_name: null, percent: null, currency: "GBP", taxable: "1020.00", tax: "198.00" } }]);
});
