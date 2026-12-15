import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, createTaxRate, get, makeApp, patch, post } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";

async function createProduct(t: TestApp, body: Record<string, unknown> = {}) {
  const reply = await post(t, "/v1/products", { name: "Consulting hour", unit_label: "hour", prices: { USD: "140.00", EUR: "130.00" }, ...body });
  assert.equal(reply.status, 201, reply.text);
  return reply.body;
}

test("creates a product with a price per currency", async () => {
  const t = makeApp();
  const product = await createProduct(t, { prices: { usd: "140.00", GBP: "110.00" } });
  assert.equal(product.object, "product");
  assert.deepEqual(product.prices, { USD: "140.00", GBP: "110.00" });
  assert.equal(product.unit_label, "hour");
  assert.equal(product.active, true);
  assert.deepEqual((await get(t, `/v1/products/${product.id}`)).body, product);
});

test("a product needs at least one good price", async () => {
  const t = makeApp();
  for (const [prices, param] of [[{}, "prices"], [{ XYZ: "1" }, "prices.XYZ"], [{ USD: 140 }, "prices.USD"], [{ USD: "-1" }, "prices.USD"], ["140", "prices"]]) {
    const reply = await post(t, "/v1/products", { name: "x", prices });
    assert.equal(reply.status, 400, JSON.stringify(prices));
    assert.equal(reply.body.error.param, param);
  }
});

test("an invoice line can name a product and take its price in the invoice's currency", async () => {
  const t = makeApp();
  const vat = await createTaxRate(t, "20", "VAT");
  const product = await createProduct(t, { tax_rate: vat.id });
  const customer = await createCustomer(t, { currency: "EUR" });
  const draft = await createDraft(t, customer.id, [{ product: product.id, quantity: "2" }]);
  assert.deepEqual(
    [draft.lines[0].description, draft.lines[0].unit_price, draft.lines[0].tax_rate, draft.lines[0].product, draft.lines[0].amount],
    ["Consulting hour", "130.00", vat.id, product.id, "260.00"],
  );
  assert.equal(draft.total, "312.00");
});

test("what the line gives wins over the product", async () => {
  const t = makeApp();
  const product = await createProduct(t);
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [{ product: product.id, quantity: "1", unit_price: "99.00", description: "Discounted hour" }]);
  assert.deepEqual([draft.lines[0].description, draft.lines[0].unit_price], ["Discounted hour", "99.00"]);
});

test("a product without a price in the currency cannot be used", async () => {
  const t = makeApp();
  const product = await createProduct(t);
  const customer = await createCustomer(t, { currency: "GBP" });
  const reply = await post(t, "/v1/invoices", { customer: customer.id, lines: [{ product: product.id, quantity: "1" }] });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "lines[0].product");
});

test("changing a product's price leaves existing invoices alone", async () => {
  const t = makeApp();
  const product = await createProduct(t);
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [{ product: product.id, quantity: "1" }]);
  await patch(t, `/v1/products/${product.id}`, { prices: { USD: "150.00" } });
  assert.equal((await get(t, `/v1/invoices/${draft.id}`)).body.total, "140.00");
  const added = await post(t, `/v1/invoices/${draft.id}/lines`, { product: product.id, quantity: "1" });
  assert.equal(added.body.total, "290.00");
});

test("inactive products are hidden from the list and cannot be sold", async () => {
  const t = makeApp();
  const product = await createProduct(t);
  await createProduct(t, { name: "Workshop day", prices: { USD: "1200.00" } });
  await patch(t, `/v1/products/${product.id}`, { active: false });
  assert.deepEqual((await get(t, "/v1/products")).body.data.map((p: { name: string }) => p.name), ["Workshop day"]);
  assert.equal((await get(t, "/v1/products?include_inactive=true")).body.total, 2);
  const customer = await createCustomer(t);
  const reply = await post(t, "/v1/invoices", { customer: customer.id, lines: [{ product: product.id, quantity: "1" }] });
  assert.equal(reply.body.error.param, "lines[0].product");
});
