import { test } from "node:test";
import assert from "node:assert/strict";
import { reportParams } from "../../src/reports/params.ts";
import { agedReceivables } from "../../src/reports/definitions/aged-receivables.ts";
import { salesByCustomer } from "../../src/reports/definitions/sales-by-customer.ts";
import { ValidationError } from "../../src/util/errors.ts";

const TODAY = "2026-03-31";
const exists = (id: string) => id === "cus_000001";

test("ages to today unless told otherwise", () => {
  assert.deepEqual(reportParams(agedReceivables, {}, TODAY, exists), { asOf: TODAY, from: null, to: null, customerId: null, currency: null });
  assert.equal(reportParams(agedReceivables, { as_of: "2026-02-28" }, TODAY, exists).asOf, "2026-02-28");
});

test("a period report covers the year so far without dates", () => {
  const params = reportParams(salesByCustomer, {}, TODAY, exists);
  assert.deepEqual([params.from, params.to], ["2026-01-01", TODAY]);
  const lastYear = reportParams(salesByCustomer, { as_of: "2025-06-30" }, TODAY, exists);
  assert.deepEqual([lastYear.from, lastYear.to], ["2025-01-01", "2025-06-30"]);
});

test("a period needs both ends, in order, and at most ten years", () => {
  assert.throws(() => reportParams(salesByCustomer, { from: "2026-01-01" }, TODAY, exists), /needs both from and to/);
  assert.throws(() => reportParams(salesByCustomer, { from: "2026-03-01", to: "2026-02-01" }, TODAY, exists), /from must not be after to/);
  assert.throws(() => reportParams(salesByCustomer, { from: "2006-01-01", to: "2026-01-01" }, TODAY, exists), /ten years/);
  assert.throws(() => reportParams(salesByCustomer, { from: "2026-1-1", to: "2026-02-01" }, TODAY, exists), /from must be a date/);
});

test("refuses parameters the report does not take", () => {
  try {
    reportParams(agedReceivables, { from: "2026-01-01", to: "2026-01-31" }, TODAY, exists);
    assert.fail("took from");
  } catch (error) {
    assert.ok(error instanceof ValidationError);
    assert.equal(error.field, "from");
    assert.equal(error.message, "aged-receivables does not take from");
  }
});

test("the customer must exist and the currency must be one the ledger has", () => {
  assert.equal(reportParams(agedReceivables, { customer: "cus_000001" }, TODAY, exists).customerId, "cus_000001");
  assert.throws(() => reportParams(agedReceivables, { customer: "cus_999999" }, TODAY, exists), /No such customer: cus_999999/);
  assert.equal(reportParams(agedReceivables, { currency: " eur " }, TODAY, exists).currency, "EUR");
  assert.throws(() => reportParams(agedReceivables, { currency: "XYZ" }, TODAY, exists), /Unsupported currency: XYZ/);
});
