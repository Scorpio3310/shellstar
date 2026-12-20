import { test } from "node:test";
import assert from "node:assert/strict";
import { report, rows, seedQuarter } from "../fixtures.ts";

test("lists what is still owed, by customer and then by due date", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables");
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.customer_name, row.currency, row.issued_on, row.due_date, row.days_overdue, row.amount_due]),
    [
      ["INV-2026-0003", "Atlas Freight", "GBP", "2026-02-10", "2026-03-12", 19, "400.00"],
      ["INV-2026-0002", "Café Lumière", "EUR", "2026-01-20", "2026-02-19", 40, "120.00"],
      ["INV-2026-0008", "Café Lumière", "EUR", "2026-03-20", "2026-04-19", 0, "240.00"],
      ["INV-2026-0001", "Harbour Coffee", "GBP", "2026-01-05", "2026-01-19", 71, "360.00"],
      ["INV-2026-0004", "Harbour Coffee", "GBP", "2026-02-10", "2026-02-24", 35, "20.00"],
      ["INV-2026-0006", "Harbour Coffee", "GBP", "2026-03-01", "2026-03-15", 16, "200.00"],
    ],
  );
});

test("puts each amount in the bucket of its age, and zero in the others", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables");
  const buckets = (row: Record<string, unknown>) => [row.current, row.days_1_30, row.days_31_60, row.days_61_90, row.days_over_90];
  assert.deepEqual(buckets(found[0]), ["0.00", "400.00", "0.00", "0.00", "0.00"]);
  assert.deepEqual(buckets(found[1]), ["0.00", "0.00", "120.00", "0.00", "0.00"]);
  assert.deepEqual(buckets(found[2]), ["240.00", "0.00", "0.00", "0.00", "0.00"]);
  assert.deepEqual(buckets(found[3]), ["0.00", "0.00", "0.00", "360.00", "0.00"]);
});

test("ages to another date, and leaves out what was issued after it", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables", { as_of: "2026-02-28" });
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.days_overdue, row.amount_due]),
    [
      ["INV-2026-0003", 0, "480.00"],
      ["INV-2026-0002", 9, "120.00"],
      ["INV-2026-0001", 40, "360.00"],
      ["INV-2026-0004", 4, "20.00"],
    ],
  );
});

test("counts what is over 90 days old in the last bucket", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "aged-receivables", { as_of: "2026-04-30", customer: "cus_000001" });
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.days_overdue, row.days_61_90, row.days_over_90]),
    [
      ["INV-2026-0001", 101, "0.00", "360.00"],
      ["INV-2026-0004", 65, "20.00", "0.00"],
      ["INV-2026-0006", 46, "0.00", "0.00"],
    ],
  );
});

test("filters by customer and by currency", async () => {
  const { t, harbour } = await seedQuarter();
  const forHarbour = await rows(t, "aged-receivables", { customer: harbour });
  assert.deepEqual(forHarbour.map((row) => row.invoice_number), ["INV-2026-0001", "INV-2026-0004", "INV-2026-0006"]);
  const inEuros = await rows(t, "aged-receivables", { currency: "eur" });
  assert.deepEqual(inEuros.map((row) => row.invoice_number), ["INV-2026-0002", "INV-2026-0008"]);
});

test("totals each currency on its own", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "aged-receivables");
  assert.deepEqual(
    reply.body.totals.map((totals: { currency: string; rows: number; values: Record<string, unknown> }) => [totals.currency, totals.rows, totals.values.amount_due, totals.values.days_1_30]),
    [
      ["EUR", 2, "360.00", "0.00"],
      ["GBP", 4, "980.00", "600.00"],
    ],
  );
});
