import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createTaxRate, get, makeApp, patch, post } from "../helpers.ts";

test("creates tax rates and lists the active ones by name", async () => {
  const t = makeApp();
  await createTaxRate(t, "20", "VAT");
  await createTaxRate(t, "8.875", "Sales tax (NY)");
  const reply = await get(t, "/v1/tax_rates");
  assert.deepEqual(reply.body.data.map((rate: { name: string; percent: string }) => [rate.name, rate.percent]), [
    ["Sales tax (NY)", "8.875"],
    ["VAT", "20"],
  ]);
});

test("a percent is a decimal string from 0 to 100", async () => {
  const t = makeApp();
  for (const percent of ["-1", "100.5", "abc", "12.34567"]) {
    const reply = await post(t, "/v1/tax_rates", { name: "Bad", percent });
    assert.equal(reply.status, 400, percent);
    assert.equal(reply.body.error.param, "percent", percent);
  }
  assert.equal((await post(t, "/v1/tax_rates", { name: "Zero", percent: "0" })).status, 201);
});

test("a rate's percent cannot change, but it can be retired", async () => {
  const t = makeApp();
  const rate = await createTaxRate(t, "20", "VAT");
  assert.equal((await patch(t, `/v1/tax_rates/${rate.id}`, { percent: "21" })).status, 400);
  const retired = await patch(t, `/v1/tax_rates/${rate.id}`, { active: false });
  assert.equal(retired.body.active, false);
  assert.equal((await get(t, "/v1/tax_rates")).body.data.length, 0);
  assert.equal((await get(t, "/v1/tax_rates?include_inactive=true")).body.data.length, 1);
});

test("new invoice lines cannot use a retired rate", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const rate = await createTaxRate(t, "20", "VAT");
  await patch(t, `/v1/tax_rates/${rate.id}`, { active: false });
  const reply = await post(t, "/v1/invoices", { customer: customer.id, lines: [{ description: "x", quantity: "1", unit_price: "1", tax_rate: rate.id }] });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "lines[0].tax_rate");
});
