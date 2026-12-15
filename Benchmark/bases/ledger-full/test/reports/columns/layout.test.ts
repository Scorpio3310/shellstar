import { test } from "node:test";
import assert from "node:assert/strict";
import { createColumnRegistry } from "../../../src/reports/columns/registry.ts";
import { layoutIds, orderedColumns, resolveLayout } from "../../../src/reports/columns/layout.ts";
import { agedReceivables } from "../../../src/reports/definitions/aged-receivables.ts";
import { REPORTS } from "../../../src/reports/definitions/index.ts";
import type { ColumnPreference } from "../../../src/preferences/preference.ts";

const registry = createColumnRegistry(REPORTS);

function preference(columns: string[], hidden: string[] = [], customer: string | null = null): ColumnPreference {
  return {
    id: "lay_1",
    report: "aged-receivables",
    customer_id: customer,
    columns,
    hidden,
    created_at: "2026-03-02T09:00:00.000Z",
    updated_at: "2026-03-02T09:00:00.000Z",
  };
}

test("without a preference a report shows its own columns, in its order", () => {
  const layout = resolveLayout(agedReceivables, registry, null);
  assert.equal(layout.source, "report");
  assert.deepEqual(layoutIds(layout), [...agedReceivables.columns]);
  assert.deepEqual(layout.sources, agedReceivables.columns.map((_, index) => index));
});

test("hidden columns are left out, and the rest keep their places in the rows", () => {
  const layout = resolveLayout(agedReceivables, registry, preference([], ["customer_name", "days_overdue"]));
  assert.equal(layout.source, "account");
  assert.deepEqual(layoutIds(layout), [
    "invoice_number",
    "currency",
    "issued_on",
    "due_date",
    "current",
    "days_1_30",
    "days_31_60",
    "days_61_90",
    "days_over_90",
    "amount_due",
  ]);
  assert.deepEqual(layout.sources, [0, 2, 3, 4, 6, 7, 8, 9, 10, 11]);
});

test("named columns come first, then the report's other columns in its order", () => {
  const ordered = orderedColumns(agedReceivables, preference(["amount_due", "customer_name"]));
  assert.deepEqual(ordered.slice(0, 4), ["amount_due", "customer_name", "invoice_number", "currency"]);
  assert.equal(ordered.length, agedReceivables.columns.length);
});

test("a preference can show optional columns", () => {
  const layout = resolveLayout(agedReceivables, registry, preference(["invoice_number", "po_number"], ["days_1_30", "days_31_60", "days_61_90", "days_over_90", "current"], "cus_000001"));
  assert.equal(layout.source, "customer");
  assert.deepEqual(layoutIds(layout), ["invoice_number", "po_number", "customer_name", "currency", "issued_on", "due_date", "days_overdue", "amount_due"]);
});

test("names a report no longer has are passed over", () => {
  const ordered = orderedColumns(agedReceivables, preference(["region", "due_date", "due_date"]));
  assert.equal(ordered[0], "due_date");
  assert.equal(ordered.filter((id) => id === "due_date").length, 1);
  assert.equal(ordered.includes("region"), false);
});

test("a preference that hides everything is ignored", () => {
  const layout = resolveLayout(agedReceivables, registry, preference([], [...agedReceivables.columns]));
  assert.equal(layout.source, "report");
  assert.deepEqual(layoutIds(layout), [...agedReceivables.columns]);
});

test("a layout's columns carry their headers and kinds", () => {
  const layout = resolveLayout(agedReceivables, registry, null);
  const due = layout.columns.find((column) => column.id === "due_date")!;
  assert.deepEqual([due.header, due.kind], ["Due", "date"]);
});
