import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, createTaxRate, get, issueInvoice, line, makeApp, recordPayment } from "../helpers.ts";

test("renders an invoice as text in the customer's locale", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, {
    name: "Northwind Analytics",
    currency: "USD",
    payment_terms_days: 30,
    address: { line1: "500 Market St", city: "San Francisco", postal_code: "94105", country: "US" },
  });
  const tax = await createTaxRate(t, "8.875", "Sales tax (NY)");
  const invoice = await issueInvoice(t, customer.id, [
    line("12.5", "140.00", tax.id, "Data pipeline review (hours)"),
    line("1", "49.99", null, "Hosted dashboard, monthly"),
  ], { po_number: "NW-4410", memo: "Thank you for your business." });
  const reply = await get(t, `/v1/invoices/${invoice.id}/render?format=text`);
  assert.equal(reply.status, 200);
  assert.match(reply.headers["content-type"], /^text\/plain/);
  const text = reply.text;
  assert.match(text, /^Brightside Studio +INVOICE INV-2026-0001$/m);
  assert.match(text, /^Bill to: {2}Northwind Analytics$/m);
  assert.match(text, /^ {10}94105 San Francisco$/m);
  assert.match(text, /^Issued: {3}2 Mar 2026$/m);
  assert.match(text, /^Due: {6}1 Apr 2026 \(Net 30\)$/m);
  assert.match(text, /^PO: {7}NW-4410$/m);
  assert.match(text, /^Data pipeline review \(hours\) +12\.5 +\$140\.00 +\$1,750\.00$/m);
  assert.match(text, /^ {2}Sales tax \(NY\) 8\.875%$/m);
  assert.match(text, /Subtotal +\$1,799\.99$/m);
  assert.match(text, /Sales tax \(NY\) 8\.875% +\$155\.31$/m);
  assert.match(text, /Total +\$1,955\.30$/m);
  assert.match(text, /Amount due +\$1,955\.30$/m);
  assert.match(text, /Thank you for your business\.\n$/);
});

test("shows what was paid", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "GBP", locale: "en-GB" });
  const invoice = await issueInvoice(t, customer.id, [line("1", "120.00")]);
  await recordPayment(t, invoice.id, "20.00");
  const text = (await get(t, `/v1/invoices/${invoice.id}/render`)).text;
  assert.match(text, /Paid +£20\.00$/m);
  assert.match(text, /Amount due +£100\.00$/m);
});

test("formats euros the German way for a German customer", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "EUR", locale: "de-DE" });
  const invoice = await issueInvoice(t, customer.id, [line("3", "1234.50")]);
  const text = (await get(t, `/v1/invoices/${invoice.id}/render`)).text.replace(/[\u00a0\u202f]/g, " ");
  assert.match(text, /Total +3\.703,50 €$/m);
});

test("a draft says it is one", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "5")]);
  const text = (await get(t, `/v1/invoices/${draft.id}/render`)).text;
  assert.match(text, /DRAFT INVOICE$/m);
  assert.doesNotMatch(text, /^Issued:/m);
});

test("renders HTML with every value escaped", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "<script>alert(1)</script> & Co" });
  const invoice = await issueInvoice(t, customer.id, [line("1", "10.00", null, 'Widgets "deluxe" <b>')]);
  const reply = await get(t, `/v1/invoices/${invoice.id}/render?format=html`);
  assert.match(reply.headers["content-type"], /^text\/html/);
  assert.ok(reply.text.startsWith("<!doctype html>"));
  assert.ok(reply.text.includes("&lt;script&gt;alert(1)&lt;/script&gt; &amp; Co"));
  assert.ok(reply.text.includes("Widgets &quot;deluxe&quot; &lt;b&gt;"));
  assert.ok(!reply.text.includes("<script>"));
  assert.ok(reply.text.includes('<tr class="due"><td colspan="3" class="n">Amount due</td><td class="n">$10.00</td></tr>'));
});

test("refuses formats it does not have", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "1")]);
  const reply = await get(t, `/v1/invoices/${invoice.id}/render?format=pdf`);
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "format");
});
