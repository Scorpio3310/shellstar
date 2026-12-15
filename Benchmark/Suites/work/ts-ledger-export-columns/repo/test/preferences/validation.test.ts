import { test } from "node:test";
import assert from "node:assert/strict";
import { MAX_LAYOUT_COLUMNS, parseLayout } from "../../src/preferences/validation.ts";
import { parseScope, scopeName } from "../../src/preferences/preference.ts";
import { agedReceivables } from "../../src/reports/definitions/aged-receivables.ts";

test("reads a layout; either list may be left out", () => {
  assert.deepEqual(parseLayout({ columns: ["due_date", "issued_on"] }, agedReceivables), { columns: ["due_date", "issued_on"], hidden: [] });
  assert.deepEqual(parseLayout({ hidden: ["customer_name"] }, agedReceivables), { columns: [], hidden: ["customer_name"] });
  assert.deepEqual(parseLayout({}, agedReceivables), { columns: [], hidden: [] });
});

test("every column must be one of the report's", () => {
  assert.throws(() => parseLayout({ columns: ["due_on"] }, agedReceivables), /aged-receivables has no column due_on/);
  assert.throws(() => parseLayout({ hidden: ["colour"] }, agedReceivables), /has no column colour/);
});

test("optional columns may be shown", () => {
  assert.deepEqual(parseLayout({ columns: ["po_number", "customer_email"] }, agedReceivables).columns, ["po_number", "customer_email"]);
});

test("a column is not shown and hidden at once, nor named twice", () => {
  assert.throws(() => parseLayout({ columns: ["due_date"], hidden: ["due_date"] }, agedReceivables), /cannot be both shown and hidden/);
  assert.throws(() => parseLayout({ columns: ["due_date", "due_date"] }, agedReceivables), /names due_date twice/);
});

test("something must be left to show", () => {
  assert.throws(() => parseLayout({ hidden: [...agedReceivables.columns] }, agedReceivables), /at least one column/);
  assert.deepEqual(parseLayout({ columns: ["po_number"], hidden: [...agedReceivables.columns] }, agedReceivables).columns, ["po_number"]);
});

test("refuses what is not a layout", () => {
  assert.throws(() => parseLayout([], agedReceivables), /body must be a JSON object/);
  assert.throws(() => parseLayout({ columns: "due_date" }, agedReceivables), /columns must be a list of column ids/);
  assert.throws(() => parseLayout({ columns: [3] }, agedReceivables), /columns must be a list of column ids/);
  assert.throws(() => parseLayout({ order: [] }, agedReceivables), /Unknown field: order/);
  const many = Array.from({ length: MAX_LAYOUT_COLUMNS + 1 }, (_, index) => `c${index}`);
  assert.throws(() => parseLayout({ hidden: many }, agedReceivables), /at most 40 columns/);
});

test("scopes are the account's default or a customer's id", () => {
  assert.deepEqual(parseScope("default"), { kind: "account" });
  assert.deepEqual(parseScope("cus_000001"), { kind: "customer", customerId: "cus_000001" });
  assert.equal(parseScope("inv_000001"), null);
  assert.equal(parseScope("cus_"), null);
  assert.equal(scopeName({ kind: "customer", customerId: "cus_000002" }), "cus_000002");
  assert.equal(scopeName({ kind: "account" }), "default");
});
