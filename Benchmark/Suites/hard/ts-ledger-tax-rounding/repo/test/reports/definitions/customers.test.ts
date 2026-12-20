import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, expectOk, get, issueInvoice, line, makeApp, post } from "../../helpers.ts";
import { putLayout, report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("ranks customers by what was invoiced to them, in each currency", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "top-customers", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.rank, row.customer_name, row.currency, row.invoices, row.total, row.share]),
    [
      [1, "Café Lumière", "EUR", 2, "360.00", "100.0"],
      [1, "Harbour Coffee", "GBP", 3, "630.00", "51.7"],
      [2, "Atlas Freight", "GBP", 2, "588.00", "48.3"],
    ],
  );
});

test("what top customers had paid by the period's end", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "top-customers", "default", { columns: ["customer_name", "amount_paid"], hidden: ["share", "rank"] });
  const body = (await report(t, "top-customers", { ...QUARTER, currency: "GBP" })).body;
  assert.deepEqual(body.rows, [
    { customer_name: "Harbour Coffee", amount_paid: "10.00", currency: "GBP", invoices: 3, total: "630.00" },
    { customer_name: "Atlas Freight", amount_paid: "188.00", currency: "GBP", invoices: 2, total: "588.00" },
  ]);
  assert.deepEqual(body.totals[0].values, { customer_name: null, amount_paid: "198.00", currency: "GBP", invoices: 5, total: "1218.00" });
});

test("customers with the same total share a rank", async () => {
  const t = makeApp({ now: "2026-05-04T09:00:00.000Z" });
  for (const [name, price] of [["Bramble", "100.00"], ["Aster", "100.00"], ["Clover", "250.00"], ["Daisy", "40.00"]]) {
    const customer = await createCustomer(t, { name, currency: "USD" });
    await issueInvoice(t, customer.id, [line("1", price)]);
  }
  const found = await rows(t, "top-customers", { from: "2026-05-01", to: "2026-05-31" });
  assert.deepEqual(
    found.map((row) => [row.rank, row.customer_name, row.share]),
    [
      [1, "Clover", "51.0"],
      [2, "Aster", "20.4"],
      [2, "Bramble", "20.4"],
      [4, "Daisy", "8.2"],
    ],
  );
});

test("top customers takes no customer", async () => {
  const { t, harbour } = await seedQuarter();
  const reply = await get(t, `/v1/reports/top-customers?customer=${harbour}`);
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.code, "invalid_parameter");
  assert.match(reply.body.error.message, /top-customers does not take customer/);
});

test("each customer's history up to a date", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "customer-activity", { as_of: "2026-03-31" });
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.currency, row.first_invoice_on, row.last_invoice_on, row.invoices, row.lifetime_invoiced, row.amount_paid, row.amount_due]),
    [
      ["Atlas Freight", "GBP", "2026-02-10", "2026-02-15", 2, "588.00", "188.00", "400.00"],
      ["Café Lumière", "EUR", "2026-01-20", "2026-03-20", 2, "360.00", "0.00", "240.00"],
      ["Harbour Coffee", "GBP", "2026-01-05", "2026-03-01", 3, "630.00", "10.00", "580.00"],
    ],
  );
});

test("customer activity as it stood at the end of February", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "customer-activity", "default", { columns: ["customer_name", "last_payment_on", "days_since_last_invoice"] });
  const found = await rows(t, "customer-activity", { as_of: "2026-02-28" });
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.invoices, row.lifetime_invoiced, row.amount_paid, row.amount_due, row.last_payment_on, row.days_since_last_invoice]),
    [
      ["Atlas Freight", 2, "588.00", "108.00", "480.00", "2026-02-20", 13],
      ["Café Lumière", 1, "120.00", "0.00", "120.00", null, 39],
      ["Harbour Coffee", 2, "390.00", "10.00", "380.00", "2026-02-10", 18],
    ],
  );
});

test("days to pay counts only invoices settled by a payment in the period", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "days-to-pay", QUARTER);
  assert.deepEqual(found, [
    {
      customer_name: "Atlas Freight",
      currency: "GBP",
      invoices: 1,
      average_days_to_pay: "5.0",
      average_days_late: "0.0",
      paid_late: 0,
      longest_days_to_pay: 5,
    },
  ]);
});

test("the slowest payers come first, with how late they were", async () => {
  const { t, invoices, harbour } = await seedQuarter();
  t.clock.set("2026-04-10T09:00:00.000Z");
  await expectOk(post(t, "/v1/payments", { invoice: invoices["INV-2026-0001"], amount: "360.00", method: "bank_transfer", received_on: "2026-04-10" }), 201);
  await expectOk(post(t, "/v1/payments", { invoice: invoices["INV-2026-0004"], amount: "20.00", method: "bank_transfer", received_on: "2026-04-10" }), 201);
  const found = await rows(t, "days-to-pay", { from: "2026-01-01", to: "2026-04-30" });
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.invoices, row.average_days_to_pay, row.average_days_late, row.paid_late, row.longest_days_to_pay]),
    [
      ["Harbour Coffee", 2, "77.0", "63.0", 2, 95],
      ["Atlas Freight", 1, "5.0", "0.0", 0, 5],
    ],
  );
  const april = await rows(t, "days-to-pay", { from: "2026-04-01", to: "2026-04-30", customer: harbour });
  assert.equal(april.length, 1);
  assert.equal(april[0].average_days_to_pay, "77.0");
});

test("an invoice settled by a credit note says nothing about paying", async () => {
  const { t, invoices } = await seedQuarter();
  await expectOk(post(t, "/v1/credit_notes", { invoice: invoices["INV-2026-0004"], amount: "20.00", reason: "Goodwill" }), 201);
  const found = await rows(t, "days-to-pay", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(
    found.map((row) => [row.customer_name, row.invoices]),
    [["Atlas Freight", 1]],
  );
});
