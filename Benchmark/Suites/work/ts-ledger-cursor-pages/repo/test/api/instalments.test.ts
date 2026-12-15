import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, get, issueInvoice, line, makeApp } from "../helpers.ts";

test("splits what is due into instalments from the due date", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { payment_terms_days: 30 });
  const invoice = await issueInvoice(t, customer.id, [line("1", "1000.00")]);
  const reply = await get(t, `/v1/invoices/${invoice.id}/instalments?count=3&interval_days=30`);
  assert.equal(reply.status, 200);
  assert.deepEqual(reply.body.data, [
    { number: 1, due_on: "2026-04-01", amount: "333.34" },
    { number: 2, due_on: "2026-05-01", amount: "333.33" },
    { number: 3, due_on: "2026-05-31", amount: "333.33" },
  ]);
});

test("drafts have no due date to start from", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10")]);
  assert.equal((await get(t, `/v1/invoices/${draft.id}/instalments`)).status, 409);
});

test("refuses counts and intervals out of range", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "10")]);
  assert.equal((await get(t, `/v1/invoices/${invoice.id}/instalments?count=0`)).body.error.param, "count");
  assert.equal((await get(t, `/v1/invoices/${invoice.id}/instalments?count=2.5`)).body.error.param, "count");
  assert.equal((await get(t, `/v1/invoices/${invoice.id}/instalments?interval_days=0`)).body.error.param, "interval_days");
});
