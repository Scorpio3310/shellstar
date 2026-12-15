import { test } from "node:test";
import assert from "node:assert/strict";
import { column } from "../../../src/reports/columns/column.ts";
import { ColumnRegistry, UnknownColumnError, createColumnRegistry } from "../../../src/reports/columns/registry.ts";
import { REPORTS } from "../../../src/reports/definitions/index.ts";
import { availableColumns } from "../../../src/reports/report.ts";
import type { ReportDefinition } from "../../../src/reports/report.ts";

function definition(overrides: Partial<ReportDefinition>): ReportDefinition {
  return { id: "test", title: "Test", description: "", params: [], columns: ["invoice_number"], optional: [], totals: [], rows: () => [], ...overrides };
}

test("every report's columns are registered, each once", () => {
  const registry = createColumnRegistry(REPORTS);
  for (const report of REPORTS) {
    const ids = availableColumns(report);
    assert.equal(new Set(ids).size, ids.length, report.id);
    for (const id of ids) assert.ok(registry.has(id), `${report.id}: ${id}`);
  }
});

test("report ids are unique and fit in a URL", () => {
  const ids = REPORTS.map((report) => report.id);
  assert.equal(new Set(ids).size, ids.length);
  for (const id of ids) assert.match(id, /^[a-z][a-z0-9-]*$/);
});

test("shared columns mean the same in every report", () => {
  const registry = createColumnRegistry(REPORTS);
  assert.deepEqual(registry.require("due_date"), registry.require("due_date"));
  assert.equal(registry.require("due_date").header, "Due");
  assert.equal(registry.require("issued_on").header, "Issued");
  assert.equal(registry.require("amount_due").kind, "amount");
});

test("refuses a report that names a column nobody registered", () => {
  assert.throws(() => createColumnRegistry([definition({ columns: ["invoice_number", "nonsense"] })]), /test: column nonsense is not registered/);
});

test("refuses a report that lists a column twice", () => {
  assert.throws(() => createColumnRegistry([definition({ columns: ["invoice_number"], optional: ["invoice_number"] })]), /listed twice/);
});

test("refuses two different columns under one id", () => {
  const registry = new ColumnRegistry().register(column("total", "Total", "amount", ""));
  assert.throws(() => registry.register(column("total", "Grand total", "amount", "")), /registered twice/);
  registry.register(column("total", "Total", "amount", "the same again"));
});

test("totals must be amounts or counts the report has", () => {
  assert.throws(() => createColumnRegistry([definition({ totals: ["total"] })]), /total total is not one of its columns/);
  assert.throws(() => createColumnRegistry([definition({ columns: ["invoice_number", "issued_on"], totals: ["issued_on"] })]), /is a date/);
});

test("an unknown column is an error of its own", () => {
  const registry = createColumnRegistry(REPORTS);
  assert.throws(() => registry.require("colour"), UnknownColumnError);
  assert.equal(registry.get("colour"), undefined);
});

test("column ids are lower case with underscores", () => {
  assert.throws(() => column("Due Date", "Due", "date", ""), /not a column id/);
  assert.throws(() => column("due-date", "Due", "date", ""), /not a column id/);
});

test("gives a report's columns default ones first", () => {
  const registry = createColumnRegistry(REPORTS);
  const aged = REPORTS.find((report) => report.id === "aged-receivables")!;
  const ids = registry.forReport(aged).map((column) => column.id);
  assert.deepEqual(ids.slice(0, aged.columns.length), [...aged.columns]);
  assert.deepEqual(ids.slice(aged.columns.length), [...aged.optional]);
  assert.deepEqual(registry.defaultsFor(aged).map((column) => column.id), [...aged.columns]);
});
