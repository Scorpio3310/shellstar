import type { Money } from "../money/money.ts";
import type { ColumnDef } from "./columns/column.ts";
import type { ReportSource } from "./source.ts";

/**
 * A value in one cell of a report. Amounts keep their currency, so that a writer can give them the right
 * number of decimals; dates are ISO dates (`2026-03-31`) and months `2026-03`; counts are whole numbers;
 * percentages and quantities are decimal strings. An empty cell is null.
 */
export type CellValue = string | number | Money | null;

/** The parameters a report may take. A report lists the ones it reads in `params`. */
export type ParamName = "as_of" | "period" | "customer" | "currency";

export const PARAM_NAMES: readonly ParamName[] = ["as_of", "period", "customer", "currency"];

export interface ReportParams {
  /** The date amounts are aged to and balances taken on, YYYY-MM-DD. Today when not given. */
  asOf: string;
  /** The period, both ends included. A report over a period needs both. */
  from: string | null;
  to: string | null;
  /** Only this customer's records. A report run for one customer uses that customer's column layout. */
  customerId: string | null;
  /** Only records in this currency. */
  currency: string | null;
}

/**
 * One row of a report. Cells are positional: one value for each column the report has (its default
 * columns, then its optional ones, as `availableColumns` lists them), whatever the layout shows and in
 * whatever order it shows them. Exports of tens of thousands of rows stay small this way, and a layout
 * never has to be known while rows are made.
 */
export interface ReportRow {
  readonly cells: readonly CellValue[];
}

/**
 * What a report is: its columns and how its rows are made. Definitions live in `reports/definitions/`,
 * one file each, and are listed in `reports/definitions/index.ts`. A definition reads the store through a
 * `ReportSource` and never changes it.
 */
export interface ReportDefinition {
  /** In URLs and on the command line: `aged-receivables`. */
  readonly id: string;
  readonly title: string;
  readonly description: string;
  readonly params: readonly ParamName[];
  /** The columns shown when no layout says otherwise, in this order. */
  readonly columns: readonly string[];
  /** Columns a layout may add. They are not shown unless a layout names them. */
  readonly optional: readonly string[];
  /** Columns that are summed, per currency, for the totals. Amounts and counts only. */
  readonly totals: readonly string[];
  /** Columns only this report has. Shared ones come from `columns/common.ts`. */
  readonly ownColumns?: readonly ColumnDef[];
  rows(source: ReportSource, params: ReportParams): ReportRow[];
}

/** Every column a report can show: its default columns, then its optional ones. Rows hold their cells in this order. */
export function availableColumns(definition: ReportDefinition): string[] {
  return [...definition.columns, ...definition.optional];
}

/**
 * A row from values keyed by column id, its cells in the report's own order. A column the values leave out
 * is an empty cell; a key that is not one of the report's columns is a mistake in the definition.
 */
export function makeRow(definition: ReportDefinition, values: Readonly<Record<string, CellValue>>): ReportRow {
  const available = availableColumns(definition);
  for (const key of Object.keys(values)) {
    if (!available.includes(key)) throw new Error(`${definition.id}: ${key} is not one of its columns`);
  }
  return { cells: available.map((id) => values[id] ?? null) };
}

/** A row's values keyed by column id. */
export function rowRecord(definition: ReportDefinition, row: ReportRow): Record<string, CellValue> {
  const record: Record<string, CellValue> = {};
  availableColumns(definition).forEach((id, index) => {
    record[id] = row.cells[index] ?? null;
  });
  return record;
}

/** Whether a report takes a parameter. */
export function takes(definition: ReportDefinition, param: ParamName): boolean {
  return definition.params.includes(param);
}
