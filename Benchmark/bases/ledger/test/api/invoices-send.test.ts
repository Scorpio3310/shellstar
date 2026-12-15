import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("sending composes an email with the invoice and a link to pay", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", email: "ap@harbour.example", currency: "GBP", locale: "en-GB", payment_terms_days: 14 });
  const invoice = await issueInvoice(t, customer.id, [line("2", "34.50", null, "Grinder burrs")]);
  const sent = await post(t, `/v1/invoices/${invoice.id}/send`);
  assert.equal(sent.status, 201);
  assert.equal(sent.body.to, "ap@harbour.example");
  assert.equal(sent.body.subject, "Invoice INV-2026-0001 from Brightside Studio: £69.00 due 16 Mar 2026");
  const message = (await get(t, `/v1/outbox/${sent.body.id}`)).body;
  assert.ok(message.text.startsWith("Hello Harbour Coffee,\n\nPlease find invoice INV-2026-0001 for £69.00 below.\n"));
  assert.match(message.text, /You can pay it online: https:\/\/pay\.test\/checkout\?invoice=INV-2026-0001&amount=6900&currency=GBP&sig=[0-9a-f]{64}\n/);
  assert.match(message.text, /Amount due +£69\.00$/m);
  assert.ok(message.html.includes("Pay £69.00 online</a>"));
});

test("a paid invoice is sent without a link to pay", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "10.00")]);
  await recordPayment(t, invoice.id, "10.00");
  const sent = await post(t, `/v1/invoices/${invoice.id}/send`);
  const message = (await get(t, `/v1/outbox/${sent.body.id}`)).body;
  assert.doesNotMatch(message.text, /pay it online/);
  assert.match(message.text, /Amount due +\$0\.00$/m);
});

test("drafts are not sent", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10.00")]);
  assert.equal((await post(t, `/v1/invoices/${draft.id}/send`)).status, 409);
  assert.equal(t.store.outbox.count(), 0);
});
