import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, createTaxRate, get, line, makeApp, post } from "../helpers.ts";

test("a new invoice is a draft in the customer's currency", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "EUR" });
  const draft = await createDraft(t, customer.id, [line("2", "45.00")], { memo: "Spring campaign", po_number: "PO-7731" });
  assert.equal(draft.object, "invoice");
  assert.equal(draft.status, "draft");
  assert.equal(draft.number, null);
  assert.equal(draft.currency, "EUR");
  assert.equal(draft.customer, customer.id);
  assert.equal(draft.memo, "Spring campaign");
  assert.equal(draft.po_number, "PO-7731");
  assert.equal(draft.issued_on, null);
  assert.equal(draft.due_on, null);
});

test("returns amounts as decimal strings", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "GBP" });
  const vat = await createTaxRate(t, "20", "VAT");
  const draft = await createDraft(t, customer.id, [line("3", "19.99", vat.id, "Mugs"), line("1", "4.50", null, "Postage")]);
  assert.deepEqual(
    draft.lines.map((l: Record<string, unknown>) => [l.description, l.quantity, l.unit_price, l.amount, l.tax, l.tax_rate]),
    [["Mugs", "3", "19.99", "59.97", "11.99", vat.id], ["Postage", "1", "4.50", "4.50", "0.00", null]],
  );
  assert.equal(draft.subtotal, "64.47");
  assert.equal(draft.tax, "11.99");
  assert.equal(draft.total, "76.46");
  assert.equal(draft.amount_due, "76.46");
  assert.equal(draft.amount_paid, "0.00");
});

test("rounds each line half up to the cent", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "1.005"), line("3", "0.335"), line("1000", "0.000125")]);
  assert.deepEqual(draft.lines.map((l: { amount: string }) => l.amount), ["1.01", "1.01", "0.13"]);
  assert.equal(draft.total, "2.15");
});

test("an invoice needs a customer that exists", async () => {
  const t = makeApp();
  const reply = await post(t, "/v1/invoices", { customer: "cus_missing", lines: [] });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "customer");
});

test("a line's tax rate must exist", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const reply = await post(t, "/v1/invoices", { customer: customer.id, lines: [{ description: "x", quantity: "1", unit_price: "1", tax_rate: "txr_nope" }] });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "lines[0].tax_rate");
});

test("reads back what it created", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10")]);
  const reply = await get(t, `/v1/invoices/${draft.id}`);
  assert.deepEqual(reply.body, draft);
});
