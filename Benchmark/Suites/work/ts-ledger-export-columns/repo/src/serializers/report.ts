import { jsonValue } from "../reports/columns/cells.ts";
import { availableColumns } from "../reports/report.ts";
import type { ReportDefinition } from "../reports/report.ts";
import type { ColumnDef } from "../reports/columns/column.ts";
import type { ColumnRegistry } from "../reports/columns/registry.ts";
import { shownTotals, shownValues } from "../reports/table.ts";
import type { ReportTable } from "../reports/table.ts";

export function serializeColumn(column: ColumnDef, shownByDefault: boolean): Record<string, unknown> {
  return {
    id: column.id,
    object: "report_column",
    header: column.header,
    kind: column.kind,
    description: column.description,
    default: shownByDefault,
  };
}

export function serializeDefinition(definition: ReportDefinition): Record<string, unknown> {
  return {
    id: definition.id,
    object: "report_definition",
    title: definition.title,
    description: definition.description,
    params: definition.params,
    columns: definition.columns,
    optional_columns: definition.optional,
  };
}

/** A report's columns, every one it can show: the default ones in their order, then the optional ones. */
export function serializeColumns(definition: ReportDefinition, registry: ColumnRegistry): Record<string, unknown>[] {
  return availableColumns(definition).map((id) => serializeColumn(registry.require(id), definition.columns.includes(id)));
}

/**
 * A run of a report as the API returns it. `columns` are the layout's, in its order, and each row is an
 * object keyed by column id (so its keys are in the same order); amounts are decimal strings.
 */
export function serializeReport(table: ReportTable): Record<string, unknown> {
  const columns = table.layout.columns;
  const keyed = (values: readonly unknown[]) => Object.fromEntries(columns.map((column, index) => [column.id, values[index]]));
  return {
    object: "report",
    report: table.definition.id,
    title: table.definition.title,
    as_of: table.params.asOf,
    from: table.params.from,
    to: table.params.to,
    customer: table.params.customerId,
    currency: table.params.currency,
    layout: table.layout.source,
    columns: columns.map((column) => ({ id: column.id, header: column.header, kind: column.kind })),
    rows: table.rows.map((row) => keyed(shownValues(table, row).map((value, index) => jsonValue(columns[index], value)))),
    totals: table.totals.map((totals) => ({
      currency: totals.currency,
      rows: totals.rows,
      values: keyed(shownTotals(table, totals).map((value, index) => jsonValue(columns[index], value))),
    })),
    generated_at: table.generatedAt,
  };
}
