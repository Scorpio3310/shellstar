import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, createTaxRate, expectOk, get, issueInvoice, line, makeApp, patch } from "../helpers.ts";

test("a customer taxed per invoice has each rate rounded once, half to even, and shared over its lines", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { tax_rounding: "invoice" });
  assert.equal(customer.tax_rounding, "invoice");
  const vat = await createTaxRate(t, "25");
  const invoice = await issueInvoice(t, customer.id, [line("1", "0.20", vat.id), line("1", "0.30", vat.id)]);
  assert.equal(invoice.tax_rounding, "invoice");
  assert.deepEqual(invoice.lines.map((l: { tax: string }) => l.tax), ["0.05", "0.07"]);
  assert.equal(invoice.tax, "0.12");
});

test("an issued invoice keeps its rounding when the customer's changes", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  assert.equal(customer.tax_rounding, "line");
  const vat = await createTaxRate(t, "25");
  const lines = [line("1", "0.31", vat.id), line("1", "0.31", vat.id), line("1", "0.31", vat.id)];
  const issued = await issueInvoice(t, customer.id, lines);
  const draft = await createDraft(t, customer.id, lines);
  await expectOk(patch(t, `/v1/customers/${customer.id}`, { tax_rounding: "invoice" }));
  assert.equal((await get(t, `/v1/invoices/${issued.id}`)).body.tax, "0.24");
  assert.equal((await get(t, `/v1/invoices/${draft.id}`)).body.tax, "0.23");
});
