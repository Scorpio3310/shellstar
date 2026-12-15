import { add, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { rowRecord } from "./report.ts";
import type { CellValue, ReportDefinition, ReportParams, ReportRow } from "./report.ts";
import { isMoney } from "./columns/cells.ts";
import type { ColumnRegistry } from "./columns/registry.ts";
import type { ReportLayout } from "./columns/layout.ts";
import type { ColumnDef } from "./columns/column.ts";

/** The sums of a report's total columns over the rows of one currency. */
export interface TotalsRow {
  currency: string;
  /** How many rows went into it. */
  rows: number;
  values: Record<string, Money | number>;
}

/** One run of a report: its rows, the columns to show them in, and its totals. Writers take this. */
export interface ReportTable {
  readonly definition: ReportDefinition;
  readonly params: ReportParams;
  readonly layout: ReportLayout;
  readonly rows: readonly ReportRow[];
  readonly totals: readonly TotalsRow[];
  /** When the report was made, an ISO instant. */
  readonly generatedAt: string;
}

export function buildTable(
  definition: ReportDefinition,
  registry: ColumnRegistry,
  params: ReportParams,
  layout: ReportLayout,
  rows: readonly ReportRow[],
  generatedAt: string,
): ReportTable {
  return { definition, params, layout, rows, totals: computeTotals(definition, registry, rows), generatedAt };
}

/**
 * Totals per currency, in currency order. Amounts of different currencies are never added together; a
 * report without a `currency` column has one totals row, in the currency of its first amount.
 */
export function computeTotals(definition: ReportDefinition, registry: ColumnRegistry, rows: readonly ReportRow[]): TotalsRow[] {
  if (definition.totals.length === 0) return [];
  const byCurrency = new Map<string, TotalsRow>();
  for (const row of rows) {
    const record = rowRecord(definition, row);
    const currency = currencyOf(record);
    if (currency === null) continue;
    let totals = byCurrency.get(currency);
    if (!totals) {
      totals = { currency, rows: 0, values: {} };
      for (const id of definition.totals) totals.values[id] = registry.require(id).kind === "amount" ? zero(currency) : 0;
      byCurrency.set(currency, totals);
    }
    totals.rows += 1;
    for (const id of definition.totals) {
      const value = record[id];
      if (value === null) continue;
      const sum = totals.values[id];
      if (isMoney(value) && isMoney(sum)) totals.values[id] = add(sum, value);
      else if (typeof value === "number" && typeof sum === "number") totals.values[id] = sum + value;
      else throw new Error(`${definition.id}: total ${id} cannot add ${JSON.stringify(value)}`);
    }
  }
  return [...byCurrency.values()].sort((a, b) => (a.currency < b.currency ? -1 : a.currency > b.currency ? 1 : 0));
}

function currencyOf(record: Record<string, CellValue>): string | null {
  if (typeof record.currency === "string") return record.currency;
  for (const value of Object.values(record)) if (isMoney(value)) return value.currency;
  return null;
}

/** A row's values for the shown columns, in the layout's order. */
export function shownValues(table: ReportTable, row: ReportRow): CellValue[] {
  const record = rowRecord(table.definition, row);
  return table.layout.columns.map((column) => record[column.id] ?? null);
}

/** A totals row's values for the shown columns: sums under total columns, the currency under `currency`. */
export function shownTotals(table: ReportTable, totals: TotalsRow): CellValue[] {
  return table.layout.columns.map((column: ColumnDef) => {
    if (column.id === "currency") return totals.currency;
    const value = totals.values[column.id];
    return value === undefined ? null : value;
  });
}
