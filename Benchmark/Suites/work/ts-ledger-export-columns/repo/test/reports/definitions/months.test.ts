import { test } from "node:test";
import assert from "node:assert/strict";
import { report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("revenue has a line for every month of the period in every currency", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "revenue-by-month", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.month, row.currency, row.invoices, row.total, row.amount_paid]),
    [
      ["2026-01", "EUR", 1, "120.00", "0.00"],
      ["2026-02", "EUR", 0, "0.00", "0.00"],
      ["2026-03", "EUR", 1, "240.00", "0.00"],
      ["2026-01", "GBP", 1, "360.00", "0.00"],
      ["2026-02", "GBP", 3, "618.00", "198.00"],
      ["2026-03", "GBP", 1, "240.00", "0.00"],
    ],
  );
});

test("a period that starts mid-month still names whole months", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "revenue-by-month", { from: "2026-02-11", to: "2026-03-10", currency: "GBP" });
  assert.deepEqual(
    found.map((row) => [row.month, row.invoices, row.total]),
    [
      ["2026-02", 1, "108.00"],
      ["2026-03", 1, "240.00"],
    ],
  );
});

test("a period with nothing in it has no lines", async () => {
  const { t } = await seedQuarter();
  assert.deepEqual(await rows(t, "revenue-by-month", { from: "2025-01-01", to: "2025-12-31" }), []);
});

test("collections show what was invoiced, collected and credited each month", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "collections-by-month", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(
    found.map((row) => [row.month, row.invoiced, row.collected, row.credited, row.net_change]),
    [
      ["2026-01", "360.00", "0.00", "0.00", "360.00"],
      ["2026-02", "618.00", "118.00", "0.00", "500.00"],
      ["2026-03", "240.00", "80.00", "40.00", "120.00"],
    ],
  );
});

test("the net changes of a period from the start add up to what is owed", async () => {
  const { t } = await seedQuarter();
  const collections = await report(t, "collections-by-month", { ...QUARTER, currency: "GBP" });
  const ageing = await report(t, "aged-receivables", { currency: "GBP" });
  assert.equal(collections.body.totals[0].values.net_change, ageing.body.totals[0].values.amount_due);
});
