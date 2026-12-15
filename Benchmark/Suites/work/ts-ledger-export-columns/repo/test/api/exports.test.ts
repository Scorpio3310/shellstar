import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, createTaxRate, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";
import { parseCsv } from "../../src/export/csv.ts";

test("exports issued invoices as CSV, oldest first", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", currency: "GBP" });
  const vat = await createTaxRate(t, "20", "VAT");
  const first = await issueInvoice(t, customer.id, [line("1", "180.00", vat.id), line("2", "34.50", vat.id)], { po_number: "HCR-1" });
  t.clock.set("2026-03-10T12:00:00.000Z");
  await issueInvoice(t, customer.id, [line("1", "9.99")]);
  await createDraft(t, customer.id, [line("1", "1")]);
  await recordPayment(t, first.id, "100.00");
  const reply = await get(t, "/v1/exports/invoices.csv");
  assert.equal(reply.status, 200);
  assert.equal(reply.headers["content-type"], "text/csv; charset=utf-8");
  assert.equal(reply.headers["content-disposition"], 'attachment; filename="invoices.csv"');
  const rows = parseCsv(reply.text);
  assert.deepEqual(rows[0], ["number", "status", "customer_id", "customer_name", "currency", "issued_on", "due_on", "subtotal", "tax", "total", "amount_credited", "amount_paid", "amount_due", "po_number"]);
  assert.deepEqual(rows.slice(1), [
    ["INV-2026-0001", "open", customer.id, "Harbour Coffee", "GBP", "2026-03-02", "2026-04-01", "249.00", "49.80", "298.80", "0.00", "100.00", "198.80", "HCR-1"],
    ["INV-2026-0002", "open", customer.id, "Harbour Coffee", "GBP", "2026-03-10", "2026-04-09", "9.99", "0.00", "9.99", "0.00", "0.00", "9.99", ""],
  ]);
  assert.ok(reply.text.endsWith("\r\n"));
});

test("limits the export to issue dates in the range", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  await issueInvoice(t, customer.id, [line("1", "1")]);
  t.clock.set("2026-04-15T12:00:00.000Z");
  await issueInvoice(t, customer.id, [line("1", "2")]);
  const april = parseCsv((await get(t, "/v1/exports/invoices.csv?from=2026-04-01&to=2026-04-30")).text);
  assert.deepEqual(april.slice(1).map((row) => row[0]), ["INV-2026-0002"]);
  assert.equal((await get(t, "/v1/exports/invoices.csv?from=2026-13-01")).status, 400);
});

test("names that look like formulas are defused, and commas quoted", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: '=HYPERLINK("http://evil.example","Click")' });
  const other = await createCustomer(t, { name: "Smith, Jones & Co" });
  await issueInvoice(t, customer.id, [line("1", "10")]);
  await issueInvoice(t, other.id, [line("1", "10")]);
  const text = (await get(t, "/v1/exports/invoices.csv")).text;
  assert.ok(text.includes(`"'=HYPERLINK(""http://evil.example"",""Click"")"`));
  assert.ok(text.includes('"Smith, Jones & Co"'));
});

test("exports payments", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Northwind" });
  const invoice = await issueInvoice(t, customer.id, [line("1", "500")]);
  await recordPayment(t, invoice.id, "125.50", { method: "card", reference: "ch_88121" });
  const rows = parseCsv((await get(t, "/v1/exports/payments.csv")).text);
  assert.deepEqual(rows, [
    ["payment_id", "received_on", "invoice_number", "customer_name", "currency", "amount", "method", "reference"],
    ["pay_000001", "2026-03-02", "INV-2026-0001", "Northwind", "USD", "125.50", "card", "ch_88121"],
  ]);
});

test("voided invoices are in the export with nothing due", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "75")]);
  await post(t, `/v1/invoices/${invoice.id}/void`);
  const rows = parseCsv((await get(t, "/v1/exports/invoices.csv")).text);
  assert.deepEqual([rows[1][1], rows[1][9], rows[1][12]], ["void", "75.00", "0.00"]);
});
