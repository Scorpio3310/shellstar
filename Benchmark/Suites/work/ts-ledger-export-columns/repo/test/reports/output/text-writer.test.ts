import { test } from "node:test";
import assert from "node:assert/strict";
import { putLayout, report, seedQuarter } from "../fixtures.ts";

test("a text table has the title, what it covers, headers and totals", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "aged-receivables-summary", { format: "text", currency: "GBP" });
  assert.equal(reply.headers["content-type"], "text/plain; charset=utf-8");
  const lines = reply.text.split("\n");
  assert.equal(lines[0], "Aged receivables by customer");
  assert.equal(lines[1], "As of 31 Mar 2026, in GBP");
  assert.match(lines[3], /^Customer +Currency +Invoices +Current +1-30 days +31-60 days +61-90 days +Over 90 days +Due amount +Oldest due$/);
  assert.match(lines[5], /^Atlas Freight +GBP +1 +0\.00 +400\.00 +0\.00 +0\.00 +0\.00 +400\.00 +2026-03-12$/);
  assert.match(lines[8], /^Total +GBP +4 +0\.00 +600\.00 +20\.00 +360\.00 +0\.00 +980\.00$/);
});

test("numbers line up on the right", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "payments-received", { format: "text", from: "2026-01-01", to: "2026-03-31" });
  const lines = reply.text.split("\n");
  const ends = ["10.00", "108.00", "80.00"].map((amount, index) => lines[5 + index].indexOf(` ${amount} `) + amount.length + 1);
  assert.equal(new Set(ends).size, 1);
});

test("a period report says its period", async () => {
  const { t, harbour } = await seedQuarter();
  const reply = await report(t, "sales-by-customer", { format: "text", from: "2026-02-01", to: "2026-02-28", customer: harbour });
  assert.equal(reply.text.split("\n")[1], `1 Feb 2026 to 28 Feb 2026, customer ${harbour}`);
});

test("says when there is nothing to report", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "credit-notes", { format: "text", from: "2026-01-01", to: "2026-01-31" });
  assert.match(reply.text, /^\(nothing to report\)$/m);
  assert.doesNotMatch(reply.text, /^Total/m);
});

test("shows the layout's columns, by their headers", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "aged-receivables", harbour, { columns: ["invoice_number", "amount_due", "po_number"], hidden: ["current", "days_1_30", "days_31_60", "days_61_90", "days_over_90", "customer_name"] });
  const reply = await report(t, "aged-receivables", { format: "text", customer: harbour });
  const lines = reply.text.split("\n");
  assert.match(lines[3], /^Invoice +Due amount +PO number +Currency +Issued +Due +Days overdue$/);
  assert.match(lines[5], /^INV-2026-0001 +360\.00 +PO-77 +GBP +2026-01-05 +2026-01-19 +71$/);
});
