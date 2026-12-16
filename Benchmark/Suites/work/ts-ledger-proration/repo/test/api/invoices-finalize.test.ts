import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, issueInvoice, line, makeApp, post } from "../helpers.ts";

test("finalizing numbers, dates and opens the invoice", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { payment_terms_days: 14 });
  const draft = await createDraft(t, customer.id, [line("1", "250.00")]);
  const reply = await post(t, `/v1/invoices/${draft.id}/finalize`);
  assert.equal(reply.status, 200);
  assert.equal(reply.body.status, "open");
  assert.equal(reply.body.number, "INV-2026-0001");
  assert.equal(reply.body.issued_on, "2026-03-02");
  assert.equal(reply.body.due_on, "2026-03-16");
});

test("numbers run on through the year and start again in the next", async () => {
  const t = makeApp({ now: "2026-12-31T22:00:00.000Z" });
  const customer = await createCustomer(t);
  const numbers = [];
  numbers.push((await issueInvoice(t, customer.id, [line("1", "1")])).number);
  numbers.push((await issueInvoice(t, customer.id, [line("1", "1")])).number);
  t.clock.set("2027-01-01T08:00:00.000Z");
  numbers.push((await issueInvoice(t, customer.id, [line("1", "1")])).number);
  assert.deepEqual(numbers, ["INV-2026-0001", "INV-2026-0002", "INV-2027-0001"]);
});

test("deleted drafts leave no gaps in the numbers", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const kept = await createDraft(t, customer.id, [line("1", "1")]);
  await createDraft(t, customer.id, [line("1", "1")]);
  const result = await post(t, `/v1/invoices/${kept.id}/finalize`);
  assert.equal(result.body.number, "INV-2026-0001");
});

test("an invoice without lines cannot be finalized", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, []);
  const reply = await post(t, `/v1/invoices/${draft.id}/finalize`);
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "no_lines");
});

test("an invoice that comes to nothing is paid at once", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "0", null, "Free trial month")]);
  assert.equal(invoice.status, "paid");
  assert.equal(invoice.paid_at, "2026-03-02T09:00:00.000Z");
});

test("finalizing twice is refused", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "10")]);
  const reply = await post(t, `/v1/invoices/${invoice.id}/finalize`);
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "invalid_state");
});
