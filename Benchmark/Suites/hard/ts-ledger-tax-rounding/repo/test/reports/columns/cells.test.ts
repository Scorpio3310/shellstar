import { test } from "node:test";
import assert from "node:assert/strict";
import { column } from "../../../src/reports/columns/column.ts";
import { csvValue, isMoney, jsonValue, textValue } from "../../../src/reports/columns/cells.ts";
import { money } from "../../../src/money/money.ts";

const amount = column("total", "Total", "amount", "");
const count = column("invoices", "Invoices", "count", "");
const date = column("issued_on", "Issued", "date", "");
const percent = column("percent", "Rate", "percent", "");

test("amounts have their currency's decimals", () => {
  assert.equal(jsonValue(amount, money(123450, "GBP")), "1234.50");
  assert.equal(jsonValue(amount, money(1500, "JPY")), "1500");
  assert.equal(jsonValue(amount, money(-2500, "KWD")), "-2.500");
});

test("counts stay numbers and dates stay text", () => {
  assert.equal(jsonValue(count, 3), 3);
  assert.equal(jsonValue(date, "2026-03-31"), "2026-03-31");
  assert.equal(jsonValue(date, null), null);
});

test("a value of the wrong kind is a mistake in the report", () => {
  assert.throws(() => jsonValue(amount, "12.00"), /total \(amount\) cannot hold "12.00"/);
  assert.throws(() => jsonValue(count, "3"), /cannot hold/);
  assert.throws(() => jsonValue(date, money(1, "GBP")), /cannot hold/);
});

test("text shows percentages with a sign and empty cells as nothing", () => {
  assert.equal(textValue(percent, "20"), "20%");
  assert.equal(textValue(count, 0), "0");
  assert.equal(textValue(date, null), "");
});

test("CSV amounts are amount cells, so a negative one is not defused as a formula", () => {
  assert.deepEqual(csvValue(amount, money(-500, "GBP")), { amount: "-5.00" });
  assert.equal(csvValue(count, 7), 7);
  assert.equal(csvValue(date, "2026-03-31"), "2026-03-31");
  assert.equal(csvValue(date, null), null);
});

test("tells money from other values", () => {
  assert.equal(isMoney(money(1, "GBP")), true);
  assert.equal(isMoney("1.00"), false);
  assert.equal(isMoney(null), false);
  assert.equal(isMoney(4), false);
});
