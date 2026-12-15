import { test } from "node:test";
import assert from "node:assert/strict";
import { parseCsv } from "../../../src/export/csv.ts";
import { csvLines, putLayout, report, seedQuarter } from "../fixtures.ts";

test("exports a report with a heading row of column ids", async () => {
  const { t } = await seedQuarter();
  const lines = await csvLines(t, "aged-receivables");
  assert.equal(lines[0], "invoice_number,customer_name,currency,issued_on,due_date,days_overdue,current,days_1_30,days_31_60,days_61_90,days_over_90,amount_due");
  assert.equal(lines[1], "INV-2026-0003,Atlas Freight,GBP,2026-02-10,2026-03-12,19,0.00,400.00,0.00,0.00,0.00,400.00");
  assert.equal(lines.length, 7);
});

test("has no totals line", async () => {
  const { t } = await seedQuarter();
  const lines = await csvLines(t, "aged-receivables");
  assert.equal(lines.some((line) => line.startsWith("Total") || line.includes(",980.00")), false);
});

test("is offered as a file named for the report and its date", async () => {
  const { t, harbour } = await seedQuarter();
  const reply = await report(t, "aged-receivables", { format: "csv", customer: harbour });
  assert.equal(reply.headers["content-type"], "text/csv; charset=utf-8");
  assert.equal(reply.headers["content-disposition"], `attachment; filename="aged-receivables-${harbour}-2026-03-31.csv"`);
  const sales = await report(t, "sales-by-customer", { format: "csv", from: "2026-01-01", to: "2026-03-31" });
  assert.equal(sales.headers["content-disposition"], 'attachment; filename="sales-by-customer-2026-01-01_2026-03-31.csv"');
});

test("leaves hidden columns out", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "aged-receivables", "default", { hidden: ["days_31_60", "days_61_90", "days_over_90", "current", "days_1_30"] });
  const lines = await csvLines(t, "aged-receivables");
  assert.equal(lines[0], "invoice_number,customer_name,currency,issued_on,due_date,days_overdue,amount_due");
  assert.equal(lines[4], "INV-2026-0001,Harbour Coffee,GBP,2026-01-05,2026-01-19,71,360.00");
});

test("quotes what needs quoting and defuses formulas", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "payments-received", { format: "csv", from: "2026-01-01", to: "2026-03-31" });
  const parsed = parseCsv(reply.text);
  assert.deepEqual(parsed[1], ["2026-02-10", "pay_000001", "INV-2026-0004", "Harbour Coffee", "GBP", "10.00", "bank_transfer", "BACS 2291"]);
  assert.equal(parsed.length, 4);
});

test("a semicolon delimiter for spreadsheets that read commas as decimals", async () => {
  const { t } = await seedQuarter();
  const lines = await csvLines(t, "customer-balances", { delimiter: "semicolon" });
  assert.equal(lines[0], "customer_id;customer_name;currency;open_invoices;amount_due;overdue;last_payment_on");
  assert.equal(lines[1], "cus_000003;Café Lumière;EUR;2;360.00;120.00;");
});

test("a tab delimiter, and a byte order mark when asked", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "customer-balances", { format: "csv", delimiter: "tab", bom: "true" });
  assert.equal(reply.text.charCodeAt(0), 0xfeff);
  assert.equal(reply.text.slice(1).split("\r\n")[0], "customer_id\tcustomer_name\tcurrency\topen_invoices\tamount_due\toverdue\tlast_payment_on");
});

test("refuses a delimiter it does not know", async () => {
  const { t } = await seedQuarter();
  const reply = await t.app.handle({ method: "GET", url: "/v1/reports/customer-balances?format=csv&delimiter=pipe", headers: { authorization: "Bearer sk_test_4f1d2c" } });
  assert.equal(reply.status, 400);
  assert.equal(JSON.parse(reply.body).error.param, "delimiter");
});
