import { test } from "node:test";
import assert from "node:assert/strict";
import { ageInDays, bucketFor, daysOverdue, spread } from "../../src/reports/aging.ts";
import { average, monthOf, monthRange, monthsBetween, resolvePeriod, startOfYear } from "../../src/reports/periods.ts";
import { money } from "../../src/money/money.ts";

test("ages from the due date, or from the issue date without one", () => {
  assert.equal(ageInDays("2026-03-01", "2026-02-01", "2026-03-31"), 30);
  assert.equal(ageInDays(null, "2026-03-21", "2026-03-31"), 10);
  assert.equal(ageInDays("2026-04-10", "2026-03-10", "2026-03-31"), -10);
  assert.equal(daysOverdue("2026-04-10", "2026-03-10", "2026-03-31"), 0);
});

test("buckets are 30 days wide, and the due date itself is current", () => {
  assert.deepEqual([-5, 0, 1, 30, 31, 60, 61, 90, 91, 400].map((age) => bucketFor(age).id), [
    "current",
    "current",
    "days_1_30",
    "days_1_30",
    "days_31_60",
    "days_31_60",
    "days_61_90",
    "days_61_90",
    "days_over_90",
    "days_over_90",
  ]);
});

test("spreads an amount into its bucket", () => {
  const cells = spread(money(1200, "EUR"), 45);
  assert.deepEqual(cells.days_31_60, money(1200, "EUR"));
  assert.deepEqual(cells.current, money(0, "EUR"));
  assert.deepEqual(Object.keys(cells), ["current", "days_1_30", "days_31_60", "days_61_90", "days_over_90"]);
});

test("months of a period, both ends included", () => {
  assert.equal(monthOf("2026-03-31"), "2026-03");
  assert.deepEqual(monthsBetween("2025-11-15", "2026-02-01"), ["2025-11", "2025-12", "2026-01", "2026-02"]);
  assert.deepEqual(monthsBetween("2026-03-01", "2026-03-31"), ["2026-03"]);
});

test("a month's first and last days", () => {
  assert.deepEqual(monthRange("2026-02"), { from: "2026-02-01", to: "2026-02-28" });
  assert.deepEqual(monthRange("2028-02"), { from: "2028-02-01", to: "2028-02-29" });
  assert.deepEqual(monthRange("2026-12"), { from: "2026-12-01", to: "2026-12-31" });
  assert.equal(startOfYear("2026-07-14"), "2026-01-01");
});

test("relative periods are seen from the day they run", () => {
  const today = "2026-05-14";
  assert.deepEqual(resolvePeriod("this_month", today), { from: "2026-05-01", to: "2026-05-14" });
  assert.deepEqual(resolvePeriod("last_month", today), { from: "2026-04-01", to: "2026-04-30" });
  assert.deepEqual(resolvePeriod("this_quarter", today), { from: "2026-04-01", to: "2026-05-14" });
  assert.deepEqual(resolvePeriod("last_quarter", today), { from: "2026-01-01", to: "2026-03-31" });
  assert.deepEqual(resolvePeriod("this_year", today), { from: "2026-01-01", to: "2026-05-14" });
  assert.deepEqual(resolvePeriod("last_year", today), { from: "2025-01-01", to: "2025-12-31" });
});

test("last month and last quarter in January reach back a year", () => {
  assert.deepEqual(resolvePeriod("last_month", "2026-01-03"), { from: "2025-12-01", to: "2025-12-31" });
  assert.deepEqual(resolvePeriod("last_quarter", "2026-01-03"), { from: "2025-10-01", to: "2025-12-31" });
});

test("averages round half up to the minor unit, never through floats", () => {
  assert.deepEqual(average(money(10000, "GBP"), 3), money(3333, "GBP"));
  assert.deepEqual(average(money(5, "GBP"), 2), money(3, "GBP"));
  assert.deepEqual(average(money(-5, "GBP"), 2), money(-3, "GBP"));
  assert.throws(() => average(money(1, "GBP"), 0), RangeError);
});
