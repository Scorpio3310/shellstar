import { test } from "node:test";
import assert from "node:assert/strict";
import { expectOk, post } from "../../helpers.ts";
import { reasonKey } from "../../../src/reports/definitions/credits-by-reason.ts";
import { putLayout, report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("invoices by the state they were in at the end of the quarter", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "invoice-states", { as_of: "2026-03-31" });
  assert.deepEqual(
    found.map((row) => [row.state, row.currency, row.invoices, row.total, row.amount_paid, row.amount_due]),
    [
      ["open", "EUR", 1, "240.00", "0.00", "240.00"],
      ["uncollectible", "EUR", 1, "120.00", "0.00", "0.00"],
      ["overdue", "GBP", 4, "1110.00", "90.00", "980.00"],
      ["paid", "GBP", 1, "108.00", "108.00", "0.00"],
      ["void", "GBP", 1, null, null, null],
    ],
  );
});

test("invoices by state at the end of February, before the write-off and the void", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "invoice-states", { as_of: "2026-02-28" });
  assert.deepEqual(
    found.map((row) => [row.state, row.currency, row.invoices, row.total, row.amount_paid, row.amount_due]),
    [
      ["overdue", "EUR", 1, "120.00", "0.00", "120.00"],
      ["open", "GBP", 1, "480.00", "0.00", "480.00"],
      ["overdue", "GBP", 2, "390.00", "10.00", "380.00"],
      ["paid", "GBP", 1, "108.00", "108.00", "0.00"],
    ],
  );
});

test("credits show on request, and totals leave void invoices out", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "invoice-states", "default", { columns: ["state", "amount_credited"], hidden: ["amount_paid"] });
  const body = (await report(t, "invoice-states", { as_of: "2026-03-31", customer: harbour })).body;
  assert.deepEqual(body.rows, [{ state: "overdue", amount_credited: "40.00", currency: "GBP", invoices: 3, total: "630.00", amount_due: "580.00" }]);
  assert.deepEqual(body.totals[0].values, { state: null, amount_credited: "40.00", currency: "GBP", invoices: 3, total: "630.00", amount_due: "580.00" });
});

test("reasons are grouped without regard to case or spacing", () => {
  assert.equal(reasonKey("  Short   delivery "), "short delivery");
  assert.equal(reasonKey("SHORT DELIVERY"), reasonKey("short delivery"));
  assert.notEqual(reasonKey("Damaged"), reasonKey("Damaged in transit"));
});

test("credit notes by reason, the largest first", async () => {
  const { t, invoices } = await seedQuarter();
  await expectOk(post(t, "/v1/credit_notes", { invoice: invoices["INV-2026-0001"], amount: "10.00", reason: "  short   delivery" }), 201);
  await expectOk(post(t, "/v1/credit_notes", { invoice: invoices["INV-2026-0003"], amount: "25.00", reason: "Damaged in transit" }), 201);
  await putLayout(t, "credits-by-reason", "default", { columns: ["reason", "share_of_credits"] });
  const body = (await report(t, "credits-by-reason", QUARTER)).body;
  assert.deepEqual(body.rows, [
    { reason: "Short delivery", share_of_credits: "66.7", currency: "GBP", credit_notes: 2, credit_amount: "50.00" },
    { reason: "Damaged in transit", share_of_credits: "33.3", currency: "GBP", credit_notes: 1, credit_amount: "25.00" },
  ]);
  assert.deepEqual(body.totals[0].values, { reason: null, share_of_credits: null, currency: "GBP", credit_notes: 3, credit_amount: "75.00" });
});

test("credits by reason for one customer", async () => {
  const { t, atlas } = await seedQuarter();
  assert.deepEqual(await rows(t, "credits-by-reason", { ...QUARTER, customer: atlas }), []);
});
