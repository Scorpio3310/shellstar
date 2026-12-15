import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("records what happens to an invoice, newest first", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50.00")]);
  await recordPayment(t, invoice.id, "50.00");
  const reply = await get(t, `/v1/events?subject=${invoice.id}`);
  assert.deepEqual(reply.body.data.map((event: { type: string }) => event.type), ["invoice.paid", "invoice.finalized", "invoice.created"]);
  const finalized = reply.body.data[1];
  assert.deepEqual(finalized.data, { number: "INV-2026-0001", total: "50.00", currency: "USD" });
  assert.equal(finalized.object, "event");
});

test("filters by type", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50.00")]);
  await recordPayment(t, invoice.id, "20.00");
  await post(t, "/v1/credit_notes", { invoice: invoice.id, amount: "5.00", reason: "Damaged box" });
  const payments = await get(t, "/v1/events?type=payment.recorded");
  assert.equal(payments.body.total, 1);
  assert.deepEqual(payments.body.data[0].data, { invoice: invoice.id, amount: "20.00", currency: "USD" });
  assert.equal((await get(t, "/v1/events?type=credit_note.issued")).body.total, 1);
  assert.equal((await get(t, "/v1/events?type=customer.created")).body.total, 1);
  assert.equal((await get(t, "/v1/events?type=invoice.exploded")).status, 400);
});

test("pages like every other list", async () => {
  const t = makeApp();
  for (let i = 0; i < 3; i += 1) await createCustomer(t);
  const reply = await get(t, "/v1/events?per_page=2&page=2");
  assert.equal(reply.body.total, 3);
  assert.equal(reply.body.data.length, 1);
});
