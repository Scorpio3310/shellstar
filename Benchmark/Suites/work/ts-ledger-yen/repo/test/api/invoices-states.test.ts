import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("voids an open invoice; nothing is due on it after", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "80.00")]);
  t.clock.advance(3_600_000);
  const reply = await post(t, `/v1/invoices/${invoice.id}/void`);
  assert.equal(reply.status, 200);
  assert.equal(reply.body.status, "void");
  assert.equal(reply.body.voided_at, "2026-03-02T10:00:00.000Z");
  assert.equal(reply.body.total, "80.00");
  assert.equal(reply.body.amount_due, "0.00");
});

test("an invoice with payments cannot be voided", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "80.00")]);
  await recordPayment(t, invoice.id, "10.00");
  const reply = await post(t, `/v1/invoices/${invoice.id}/void`);
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "has_payments");
});

test("drafts are deleted, not voided", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "1")]);
  assert.equal((await post(t, `/v1/invoices/${draft.id}/void`)).status, 409);
});

test("an uncollectible invoice still takes payments and becomes paid", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50.00")]);
  const marked = await post(t, `/v1/invoices/${invoice.id}/mark_uncollectible`);
  assert.equal(marked.body.status, "uncollectible");
  assert.equal(marked.body.marked_uncollectible_at, "2026-03-02T09:00:00.000Z");
  assert.equal((await recordPayment(t, invoice.id, "50.00")).status, 201);
  const paid = await post(t, `/v1/invoices/${invoice.id}/void`);
  assert.equal(paid.status, 409);
});

test("a void invoice cannot be written off", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50.00")]);
  await post(t, `/v1/invoices/${invoice.id}/void`);
  assert.equal((await post(t, `/v1/invoices/${invoice.id}/mark_uncollectible`)).status, 409);
});
