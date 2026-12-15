import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, get, issueInvoice, line, makeApp, recordPayment } from "../helpers.ts";

test("records a payment and lowers what is due", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "120.00")]);
  const reply = await recordPayment(t, invoice.id, "20.50", { reference: "BACS 0042", method: "bank_transfer" });
  assert.equal(reply.status, 201);
  assert.equal(reply.body.object, "payment");
  assert.equal(reply.body.amount, "20.50");
  assert.equal(reply.body.currency, "USD");
  assert.equal(reply.body.received_on, "2026-03-02");
  const after = (await get(t, `/v1/invoices/${invoice.id}`)).body;
  assert.equal(after.amount_paid, "20.50");
  assert.equal(after.amount_due, "99.50");
  assert.equal(after.status, "open");
});

test("an invoice paid in full is paid", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "120.00")]);
  await recordPayment(t, invoice.id, "100");
  t.clock.advance(86_400_000);
  await recordPayment(t, invoice.id, "20");
  const after = (await get(t, `/v1/invoices/${invoice.id}`)).body;
  assert.equal(after.status, "paid");
  assert.equal(after.paid_at, "2026-03-03T09:00:00.000Z");
  assert.equal(after.amount_due, "0.00");
});

test("more than is due is refused", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "120.00")]);
  const reply = await recordPayment(t, invoice.id, "120.01");
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "overpayment");
  assert.match(reply.body.error.message, /120\.00 USD/);
});

test("a payment is in the invoice's currency", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "EUR" });
  const invoice = await issueInvoice(t, customer.id, [line("1", "50")]);
  const wrong = await recordPayment(t, invoice.id, "50", { currency: "USD" });
  assert.equal(wrong.status, 400);
  assert.equal(wrong.body.error.param, "currency");
  assert.equal((await recordPayment(t, invoice.id, "50", { currency: "eur" })).status, 201);
});

test("an amount is positive and no finer than a cent", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50")]);
  for (const amount of ["0", "-5", "10.005", "ten", "1e2"]) {
    const reply = await recordPayment(t, invoice.id, amount);
    assert.equal(reply.status, 400, amount);
    assert.equal(reply.body.error.param, "amount", amount);
  }
  const number = await recordPayment(t, invoice.id, 10 as unknown as string);
  assert.equal(number.body.error.param, "amount");
});

test("drafts and void invoices take no payments", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "50")]);
  const reply = await recordPayment(t, draft.id, "10");
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "invoice_not_payable");
});

test("a payment cannot be received in the future", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50")]);
  assert.equal((await recordPayment(t, invoice.id, "10", { received_on: "2026-03-03" })).body.error.param, "received_on");
  assert.equal((await recordPayment(t, invoice.id, "10", { received_on: "2026-02-27" })).body.received_on, "2026-02-27");
});

test("lists payments by invoice and by date received", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const a = await issueInvoice(t, customer.id, [line("1", "50")]);
  const b = await issueInvoice(t, customer.id, [line("1", "50")]);
  await recordPayment(t, a.id, "10", { received_on: "2026-02-20" });
  await recordPayment(t, a.id, "15", { received_on: "2026-03-01" });
  await recordPayment(t, b.id, "5", { received_on: "2026-03-02" });
  assert.equal((await get(t, `/v1/payments?invoice=${a.id}`)).body.total, 2);
  const march = await get(t, "/v1/payments?from=2026-03-01&to=2026-03-31");
  assert.deepEqual(march.body.data.map((p: { amount: string }) => p.amount).sort(), ["15.00", "5.00"]);
  assert.equal((await get(t, "/v1/payments?from=2026-04-01&to=2026-03-01")).body.error.param, "from");
});

test("reads a payment back, and a missing one is not found", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50")]);
  const made = (await recordPayment(t, invoice.id, "12.34", { reference: "ch_1" })).body;
  const read = await get(t, `/v1/payments/${made.id}`);
  assert.deepEqual(read.body, made);
  assert.equal(read.body.invoice, invoice.id);
  assert.equal((await get(t, "/v1/payments/pay_missing")).status, 404);
});

test("a payment's fields are checked", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "50")]);
  assert.equal((await recordPayment(t, invoice.id, "1", { method: "barter" })).body.error.param, "method");
  assert.equal((await recordPayment(t, invoice.id, "1", { reference: "x".repeat(201) })).body.error.param, "reference");
  assert.equal((await recordPayment(t, "inv_missing", "1")).status, 400);
  assert.equal((await recordPayment(t, invoice.id, "1", { tip: "2" })).body.error.param, "tip");
});
