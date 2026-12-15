import { test } from "node:test";
import assert from "node:assert/strict";
import { expectOk, post } from "../../helpers.ts";
import { at, putLayout, report, rows, seedQuarter } from "../fixtures.ts";

test("sums the ageing per customer and currency", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables-summary");
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.currency, row.invoices, row.current, row.days_1_30, row.days_31_60, row.days_61_90, row.amount_due, row.oldest_due_date]),
    [
      ["Atlas Freight", "GBP", 1, "0.00", "400.00", "0.00", "0.00", "400.00", "2026-03-12"],
      ["Café Lumière", "EUR", 2, "240.00", "0.00", "120.00", "0.00", "360.00", "2026-02-19"],
      ["Harbour Coffee", "GBP", 3, "0.00", "200.00", "20.00", "360.00", "580.00", "2026-01-19"],
    ],
  );
});

test("the summary shows a customer's terms when asked", async () => {
  const { t, atlas } = await seedQuarter();
  await putLayout(t, "aged-receivables-summary", "default", { columns: ["customer_name", "payment_terms_days"] });
  const found = await rows(t, "aged-receivables-summary", { customer: atlas });
  assert.equal(found[0].payment_terms_days, 30);
});

test("lists open invoices with what was charged, paid and credited, soonest due first", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "open-invoices");
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.total, row.amount_paid, row.amount_credited, row.amount_due]),
    [
      ["INV-2026-0001", "360.00", "0.00", "0.00", "360.00"],
      ["INV-2026-0004", "30.00", "10.00", "0.00", "20.00"],
      ["INV-2026-0003", "480.00", "80.00", "0.00", "400.00"],
      ["INV-2026-0006", "240.00", "0.00", "40.00", "200.00"],
      ["INV-2026-0008", "240.00", "0.00", "0.00", "240.00"],
    ],
  );
});

test("gives each customer's balance, the largest first, and when they last paid", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "customer-balances");
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.currency, row.open_invoices, row.amount_due, row.overdue, row.last_payment_on]),
    [
      ["Café Lumière", "EUR", 2, "360.00", "120.00", null],
      ["Harbour Coffee", "GBP", 3, "580.00", "580.00", "2026-02-10"],
      ["Atlas Freight", "GBP", 1, "400.00", "400.00", "2026-03-26"],
    ],
  );
});

test("a balance's last payment is the last one up to the report's date", async () => {
  const { t, atlas } = await seedQuarter();
  const found = await rows(t, "customer-balances", { customer: atlas, as_of: "2026-03-20" });
  assert.deepEqual(found.map((row) => [row.amount_due, row.last_payment_on]), [["480.00", "2026-02-20"]]);
});

test("customers who owe nothing have no balance line", async () => {
  const { t, atlas, invoices } = await seedQuarter();
  at(t, "2026-03-31");
  await expectOk(post(t, "/v1/payments", { invoice: invoices["INV-2026-0003"], amount: "400.00", method: "bank_transfer", received_on: "2026-03-31" }), 201);
  const found = await rows(t, "customer-balances");
  assert.equal(found.some((row) => row.customer_id === atlas), false);
});

test("lists invoices written off, with how overdue they were then", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "uncollectible", "default", { columns: ["invoice_number", "days_overdue_when_marked"] });
  const reply = await report(t, "uncollectible");
  assert.deepEqual(reply.body.rows, [
    { invoice_number: "INV-2026-0002", days_overdue_when_marked: 34, customer_name: "Café Lumière", currency: "EUR", issued_on: "2026-01-20", marked_uncollectible_on: "2026-03-25", amount_due: "120.00" },
  ]);
  const before = await rows(t, "uncollectible", { as_of: "2026-03-24" });
  assert.deepEqual(before, []);
});

test("open invoices on an earlier date show what was paid and credited by then", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "open-invoices", { as_of: "2026-03-02" });
  // INV-2026-0002 was only written off on 03-25, so it was still open then.
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.total, row.amount_paid, row.amount_credited, row.amount_due]),
    [
      ["INV-2026-0001", "360.00", "0.00", "0.00", "360.00"],
      ["INV-2026-0002", "120.00", "0.00", "0.00", "120.00"],
      ["INV-2026-0004", "30.00", "10.00", "0.00", "20.00"],
      ["INV-2026-0003", "480.00", "0.00", "0.00", "480.00"],
      ["INV-2026-0006", "240.00", "0.00", "0.00", "240.00"],
    ],
  );
});

test("an invoice paid since still counts on a date before it was paid", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables", { as_of: "2026-02-18" });
  assert.ok(found.some((row) => row.invoice_number === "INV-2026-0005" && row.amount_due === "108.00"));
  const later = await rows(t, "aged-receivables", { as_of: "2026-02-20" });
  assert.equal(later.some((row) => row.invoice_number === "INV-2026-0005"), false);
});
