import { test } from "node:test";
import assert from "node:assert/strict";
import { get, makeApp } from "../helpers.ts";
import { putLayout, report, seedQuarter } from "../reports/fixtures.ts";

test("lists the reports there are", async () => {
  const t = makeApp();
  const reply = await get(t, "/v1/reports");
  assert.equal(reply.status, 200);
  const ids = reply.body.data.map((report: { id: string }) => report.id);
  assert.equal(ids[0], "aged-receivables");
  assert.equal(ids.length, 23);
  assert.deepEqual(reply.body.data[0], {
    id: "aged-receivables",
    object: "report_definition",
    title: "Aged receivables",
    description: "Invoices still owed on a date, by how long they have been overdue.",
    params: ["as_of", "customer", "currency"],
    columns: ["invoice_number", "customer_name", "currency", "issued_on", "due_date", "days_overdue", "current", "days_1_30", "days_31_60", "days_61_90", "days_over_90", "amount_due"],
    optional_columns: ["customer_id", "customer_email", "po_number", "status", "bucket"],
  });
});

test("describes a report's columns", async () => {
  const t = makeApp();
  const reply = await get(t, "/v1/reports/payments-received/columns");
  assert.equal(reply.status, 200);
  assert.deepEqual(reply.body.data[0], { id: "received_on", object: "report_column", header: "Received", kind: "date", description: "The date the money arrived.", default: true });
  assert.deepEqual(reply.body.data.at(-1).id, "customer_email");
  assert.equal(reply.body.data.at(-1).default, false);
});

test("a report as JSON names its columns and keys its rows by them", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "customer-balances", { currency: "EUR" });
  assert.equal(reply.headers["content-type"], "application/json; charset=utf-8");
  assert.deepEqual(reply.body.columns.map((column: { id: string }) => column.id), ["customer_id", "customer_name", "currency", "open_invoices", "amount_due", "overdue", "last_payment_on"]);
  assert.deepEqual(reply.body.rows, [
    { customer_id: "cus_000003", customer_name: "Café Lumière", currency: "EUR", open_invoices: 2, amount_due: "360.00", overdue: "120.00", last_payment_on: null },
  ]);
  assert.equal(reply.body.as_of, "2026-03-31");
  assert.equal(reply.body.layout, "report");
  assert.equal(reply.body.generated_at, "2026-03-31T09:00:00.000Z");
});

test("JSON follows a customer's layout, in its order", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "aged-receivables", harbour, { columns: ["due_date", "issued_on", "amount_due"], hidden: ["customer_name"] });
  const reply = await report(t, "aged-receivables", { customer: harbour });
  assert.equal(reply.body.layout, "customer");
  assert.deepEqual(reply.body.columns.slice(0, 4).map((column: { id: string }) => column.id), ["due_date", "issued_on", "amount_due", "invoice_number"]);
  assert.deepEqual(Object.keys(reply.body.rows[0]).slice(0, 4), ["due_date", "issued_on", "amount_due", "invoice_number"]);
  assert.deepEqual([reply.body.rows[0].due_date, reply.body.rows[0].issued_on], ["2026-01-19", "2026-01-05"]);
});

test("an unknown report is 404, a wrong parameter 400", async () => {
  const { t } = await seedQuarter();
  const missing = await get(t, "/v1/reports/profit-and-loss");
  assert.equal(missing.status, 404);
  assert.equal(missing.body.error.message, "No such report: profit-and-loss");
  const wrong = await get(t, "/v1/reports/aged-receivables?from=2026-01-01&to=2026-01-31");
  assert.equal(wrong.status, 400);
  assert.deepEqual(wrong.body.error, { code: "invalid_parameter", message: "aged-receivables does not take from", param: "from" });
  const format = await get(t, "/v1/reports/aged-receivables?format=xlsx");
  assert.equal(format.status, 400);
  assert.equal(format.body.error.param, "format");
  const customer = await get(t, "/v1/reports/aged-receivables?customer=cus_999999");
  assert.equal(customer.status, 400);
  assert.equal(customer.body.error.param, "customer");
});

test("reports need an API key and change nothing", async () => {
  const { t } = await seedQuarter();
  const before = JSON.stringify(t.store.data());
  await report(t, "aged-receivables", { format: "csv" });
  await report(t, "sales-by-customer");
  assert.equal(JSON.stringify(t.store.data()), before);
  const anonymous = await t.app.handle({ method: "GET", url: "/v1/reports" });
  assert.equal(anonymous.status, 401);
});
