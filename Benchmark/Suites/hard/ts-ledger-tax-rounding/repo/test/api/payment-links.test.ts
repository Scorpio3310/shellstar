import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";
import { verifyPaymentLink } from "../../src/payments/payment-links.ts";

test("a payment link asks for what is due, in minor units", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "USD" });
  const invoice = await issueInvoice(t, customer.id, [line("1", "1234.56")]);
  await recordPayment(t, invoice.id, "200.00");
  const reply = await post(t, `/v1/invoices/${invoice.id}/payment_link`);
  assert.equal(reply.status, 200);
  assert.equal(reply.body.amount_minor, 103456);
  assert.equal(reply.body.currency, "USD");
  assert.equal(reply.body.invoice, "INV-2026-0001");
  const url = new URL(reply.body.url);
  assert.equal(url.origin + url.pathname, "https://pay.test/checkout");
  assert.equal(url.searchParams.get("amount"), "103456");
  assert.equal(url.searchParams.get("currency"), "USD");
  assert.equal(url.searchParams.get("invoice"), "INV-2026-0001");
});

test("the link is signed with the configured secret", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "EUR" });
  const invoice = await issueInvoice(t, customer.id, [line("2", "19.95")]);
  const { url } = (await post(t, `/v1/invoices/${invoice.id}/payment_link`)).body;
  assert.ok(verifyPaymentLink(url, "test-secret"));
  assert.equal(verifyPaymentLink(url, "another-secret"), false);
  assert.equal(verifyPaymentLink(url.replace("amount=3990", "amount=1"), "test-secret"), false);
});

test("no link for an invoice with nothing to pay", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10")]);
  const paid = await issueInvoice(t, customer.id, [line("1", "10")]);
  await recordPayment(t, paid.id, "10");
  for (const id of [draft.id, paid.id]) {
    const reply = await post(t, `/v1/invoices/${id}/payment_link`);
    assert.equal(reply.status, 409);
    assert.equal(reply.body.error.code, "invoice_not_payable");
  }
});
