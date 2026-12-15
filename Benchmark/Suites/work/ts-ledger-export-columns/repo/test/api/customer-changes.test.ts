import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, issueInvoice, line, makeApp, patch, post, recordPayment } from "../helpers.ts";

test("changes a customer's details", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const reply = await patch(t, `/v1/customers/${customer.id}`, { name: "New Name Ltd", payment_terms_days: 14, tax_exempt: true });
  assert.equal(reply.status, 200);
  assert.equal(reply.body.name, "New Name Ltd");
  assert.equal(reply.body.payment_terms_days, 14);
  assert.equal(reply.body.tax_exempt, true);
  assert.equal(reply.body.email, customer.email);
});

test("a customer's currency never changes", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const reply = await patch(t, `/v1/customers/${customer.id}`, { currency: "EUR" });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "currency");
});

test("an email cannot move to another customer's", async () => {
  const t = makeApp();
  const a = await createCustomer(t, { email: "a@example.com" });
  await createCustomer(t, { email: "b@example.com" });
  const reply = await patch(t, `/v1/customers/${a.id}`, { email: "b@example.com" });
  assert.equal(reply.status, 409);
  assert.equal((await patch(t, `/v1/customers/${a.id}`, { email: "A@example.com" })).status, 200);
});

test("archived customers leave lists and get no new invoices", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const archived = await post(t, `/v1/customers/${customer.id}/archive`);
  assert.equal(archived.body.archived_at, "2026-03-02T09:00:00.000Z");
  assert.equal((await get(t, "/v1/customers")).body.total, 0);
  assert.equal((await get(t, "/v1/customers?include_archived=true")).body.total, 1);
  const reply = await post(t, "/v1/invoices", { customer: customer.id, lines: [] });
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "customer_archived");
});

test("the balance is what open invoices still owe", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const a = await issueInvoice(t, customer.id, [line("1", "100.00")]);
  await issueInvoice(t, customer.id, [line("2", "25.50")]);
  await recordPayment(t, a.id, "40.00");
  const reply = await get(t, `/v1/customers/${customer.id}/balance`);
  assert.deepEqual(reply.body, { object: "balance", customer: customer.id, currency: "USD", amount_due: "111.00", open_invoices: 2 });
});
