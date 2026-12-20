import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, expectOk, issueInvoice, line, post } from "../../helpers.ts";
import { mondayOf } from "../../../src/reports/definitions/cash-forecast.ts";
import { putLayout, report, rows, seedQuarter } from "../fixtures.ts";

test("weeks start on Monday", () => {
  assert.equal(mondayOf("2026-03-30"), "2026-03-30");
  assert.equal(mondayOf("2026-03-31"), "2026-03-30");
  assert.equal(mondayOf("2026-04-05"), "2026-03-30");
  assert.equal(mondayOf("2026-01-01"), "2025-12-29");
});

test("what was owed at the start of March, by the week it fell due", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "cash-forecast", { as_of: "2026-03-02" });
  assert.deepEqual(
    found.map((row) => [row.currency, row.week, row.week_starting, row.invoices, row.expected, row.running_total]),
    [
      ["EUR", "overdue", null, 1, "120.00", "120.00"],
      ["GBP", "overdue", null, 2, "380.00", "380.00"],
      ["GBP", "2026-03-09", "2026-03-09", 2, "720.00", "1100.00"],
    ],
  );
});

test("invoices written off are not expected", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "cash-forecast", { as_of: "2026-03-31", currency: "EUR" });
  assert.deepEqual(
    found.map((row) => [row.week, row.invoices, row.expected]),
    [["2026-04-13", 1, "240.00"]],
  );
});

test("anything due after thirteen weeks is one later row", async () => {
  const { t } = await seedQuarter();
  const slow = await createCustomer(t, { name: "Slowpoke Ltd", currency: "GBP", payment_terms_days: 120 });
  await issueInvoice(t, slow.id, [line("1", "50.00")]);
  const found = await rows(t, "cash-forecast", { as_of: "2026-03-31", currency: "GBP" });
  assert.deepEqual(
    found.map((row) => [row.week, row.week_starting, row.invoices, row.expected, row.running_total]),
    [
      ["overdue", null, 4, "980.00", "980.00"],
      ["later", null, 1, "50.00", "1030.00"],
    ],
  );
});

test("totals per currency, and the week's last day on request", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "cash-forecast", "default", { columns: ["week_starting", "week_ending", "expected"], hidden: ["running_total"] });
  const body = (await report(t, "cash-forecast", { as_of: "2026-03-02" })).body;
  assert.deepEqual(body.rows[2], { week_starting: "2026-03-09", week_ending: "2026-03-15", expected: "720.00", currency: "GBP", week: "2026-03-09", invoices: 2 });
  assert.deepEqual(
    body.totals.map((total: any) => [total.currency, total.values.invoices, total.values.expected]),
    [
      ["EUR", 1, "120.00"],
      ["GBP", 4, "1100.00"],
    ],
  );
});

test("a payment received after the report's date does not change it", async () => {
  const { t, invoices } = await seedQuarter();
  const before = await rows(t, "cash-forecast", { as_of: "2026-03-02" });
  t.clock.set("2026-04-02T09:00:00.000Z");
  await expectOk(post(t, "/v1/payments", { invoice: invoices["INV-2026-0001"], amount: "360.00", method: "card", received_on: "2026-04-02" }), 201);
  assert.deepEqual(await rows(t, "cash-forecast", { as_of: "2026-03-02" }), before);
});
