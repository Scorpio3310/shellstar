import { test } from "node:test";
import assert from "node:assert/strict";
import { planInstalments } from "../../src/invoices/instalments.ts";
import { money } from "../../src/money/money.ts";

test("splits what is due into dated instalments", () => {
  const plan = planInstalments(money(100000, "USD"), 3, "2026-04-01", 30);
  assert.deepEqual(
    plan.map((instalment) => [instalment.number, instalment.due_on, instalment.amount.minor]),
    [[1, "2026-04-01", 33334], [2, "2026-05-01", 33333], [3, "2026-05-31", 33333]],
  );
});

test("one instalment is the whole amount", () => {
  assert.deepEqual(planInstalments(money(4999, "EUR"), 1, "2026-04-01", 30).map((i) => i.amount.minor), [4999]);
});

test("refuses counts out of range", () => {
  assert.throws(() => planInstalments(money(100, "USD"), 0, "2026-04-01", 30), RangeError);
  assert.throws(() => planInstalments(money(100, "USD"), 25, "2026-04-01", 30), RangeError);
});
