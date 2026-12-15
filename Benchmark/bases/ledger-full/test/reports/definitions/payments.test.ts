import { test } from "node:test";
import assert from "node:assert/strict";
import { putLayout, report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("lists payments in the order they were received", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "payments-received", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.received_on, row.invoice_number, row.customer_name, row.amount, row.method, row.reference]),
    [
      ["2026-02-10", "INV-2026-0004", "Harbour Coffee", "10.00", "bank_transfer", "BACS 2291"],
      ["2026-02-20", "INV-2026-0005", "Atlas Freight", "108.00", "card", "ch_8812"],
      ["2026-03-26", "INV-2026-0003", "Atlas Freight", "80.00", "cheque", "000418"],
    ],
  );
});

test("payments of one customer, with their email", async () => {
  const { t, atlas } = await seedQuarter();
  await putLayout(t, "payments-received", "default", { columns: ["received_on", "customer_email", "amount"], hidden: ["payment_id", "reference"] });
  const found = await rows(t, "payments-received", { ...QUARTER, customer: atlas });
  assert.deepEqual(found, [
    { received_on: "2026-02-20", customer_email: "accounts@atlas.example", amount: "108.00", invoice_number: "INV-2026-0005", customer_name: "Atlas Freight", currency: "GBP", method: "card" },
    { received_on: "2026-03-26", customer_email: "accounts@atlas.example", amount: "80.00", invoice_number: "INV-2026-0003", customer_name: "Atlas Freight", currency: "GBP", method: "cheque" },
  ]);
});

test("sums payments by method in the ledger's order of methods", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "payments-by-method", "default", { columns: ["payment_method", "payments", "received", "largest_payment"] });
  const reply = await report(t, "payments-by-method", QUARTER);
  assert.deepEqual(
    reply.body.rows.map((row: Record<string, unknown>) => [row.payment_method, row.payments, row.received, row.largest_payment]),
    [
      ["bank_transfer", 1, "10.00", "10.00"],
      ["card", 1, "108.00", "108.00"],
      ["cheque", 1, "80.00", "80.00"],
    ],
  );
  assert.deepEqual(reply.body.totals[0].values.received, "198.00");
});

test("lists credit notes with the invoice they reduce", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "credit-notes", "default", { columns: ["credit_note_number", "issued_on"] });
  const found = await rows(t, "credit-notes", QUARTER);
  assert.deepEqual(found, [
    {
      credit_note_number: "CN-2026-0001",
      issued_on: "2026-03-01",
      credited_on: "2026-03-03",
      invoice_number: "INV-2026-0006",
      customer_name: "Harbour Coffee",
      currency: "GBP",
      credit_amount: "40.00",
      reason: "Short delivery",
    },
  ]);
  assert.deepEqual(await rows(t, "credit-notes", { from: "2026-01-01", to: "2026-03-02" }), []);
});
