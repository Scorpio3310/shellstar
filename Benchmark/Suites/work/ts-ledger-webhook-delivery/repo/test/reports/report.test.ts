import { test } from "node:test";
import assert from "node:assert/strict";
import { availableColumns, makeRow, rowRecord, takes } from "../../src/reports/report.ts";
import { paymentsReceived } from "../../src/reports/definitions/payments-received.ts";
import { money } from "../../src/money/money.ts";

test("a row holds one cell per column, in the report's own order", () => {
  const row = makeRow(paymentsReceived, { amount: money(1000, "GBP"), received_on: "2026-03-01", customer_email: "a@example.com" });
  assert.equal(row.cells.length, availableColumns(paymentsReceived).length);
  assert.equal(row.cells[0], "2026-03-01");
  assert.deepEqual(row.cells[5], money(1000, "GBP"));
  assert.equal(row.cells.at(-1), "a@example.com");
  assert.equal(row.cells[1], null);
});

test("a value for a column the report does not have is a mistake", () => {
  assert.throws(() => makeRow(paymentsReceived, { due_date: "2026-03-01" }), /payments-received: due_date is not one of its columns/);
});

test("a row's record has every column, keyed by id", () => {
  const row = makeRow(paymentsReceived, { payment_id: "pay_000001", method: "card" });
  const record = rowRecord(paymentsReceived, row);
  assert.deepEqual(Object.keys(record), availableColumns(paymentsReceived));
  assert.equal(record.payment_id, "pay_000001");
  assert.equal(record.method, "card");
  assert.equal(record.reference, null);
});

test("knows which parameters a report takes", () => {
  assert.equal(takes(paymentsReceived, "period"), true);
  assert.equal(takes(paymentsReceived, "as_of"), false);
});
