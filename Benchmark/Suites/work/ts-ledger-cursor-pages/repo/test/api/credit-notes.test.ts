import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("a credit note lowers what is due", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "200.00")]);
  const reply = await post(t, "/v1/credit_notes", { invoice: invoice.id, amount: "25.00", reason: "Delivered late" });
  assert.equal(reply.status, 201);
  assert.equal(reply.body.number, "CN-2026-0001");
  assert.equal(reply.body.amount, "25.00");
  const after = (await get(t, `/v1/invoices/${invoice.id}`)).body;
  assert.equal(after.amount_credited, "25.00");
  assert.equal(after.amount_due, "175.00");
});

test("crediting the rest settles the invoice", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "200.00")]);
  await recordPayment(t, invoice.id, "150.00");
  await post(t, "/v1/credit_notes", { invoice: invoice.id, amount: "50.00", reason: "Goodwill" });
  assert.equal((await get(t, `/v1/invoices/${invoice.id}`)).body.status, "paid");
});

test("cannot credit more than is due", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "200.00")]);
  const reply = await post(t, "/v1/credit_notes", { invoice: invoice.id, amount: "200.01", reason: "Too much" });
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "credit_exceeds_due");
});

test("lists the credit notes of an invoice", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const a = await issueInvoice(t, customer.id, [line("1", "100")]);
  const b = await issueInvoice(t, customer.id, [line("1", "100")]);
  await post(t, "/v1/credit_notes", { invoice: a.id, amount: "1", reason: "x" });
  await post(t, "/v1/credit_notes", { invoice: b.id, amount: "2", reason: "y" });
  const reply = await get(t, `/v1/credit_notes?invoice=${b.id}`);
  assert.deepEqual(reply.body.data.map((note: { amount: string }) => note.amount), ["2.00"]);
  assert.equal((await get(t, "/v1/credit_notes")).body.data.length, 2);
});

test("a reason is required", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "100")]);
  const reply = await post(t, "/v1/credit_notes", { invoice: invoice.id, amount: "1" });
  assert.equal(reply.body.error.param, "reason");
});
