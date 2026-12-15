/**
 * Report columns. Since 4.2 every column of every report is described once, here and in the column
 * registry, instead of each report spelling out its own header row: a column's id is what CSV exports and
 * layouts call it, its header is what people read, and its kind says how its values are written.
 */

/**
 * - `text`: names, numbers of invoices, references;
 * - `date`: an ISO date, `2026-03-31`;
 * - `month`: `2026-03`;
 * - `amount`: a `Money`, written with its currency's decimals;
 * - `count`: a whole number;
 * - `decimal`: a decimal string such as a quantity, `12.5`;
 * - `percent`: a decimal string, `20` for 20%.
 */
export type ColumnKind = "text" | "date" | "month" | "amount" | "count" | "decimal" | "percent";

export const COLUMN_KINDS: readonly ColumnKind[] = ["text", "date", "month", "amount", "count", "decimal", "percent"];

export interface ColumnDef {
  /** Lower case with underscores: the CSV heading, and the name layouts use. */
  readonly id: string;
  /** For people: the heading of text tables and the `header` in JSON. */
  readonly header: string;
  readonly kind: ColumnKind;
  readonly description: string;
}

const ID = /^[a-z][a-z0-9_]*$/;

export function column(id: string, header: string, kind: ColumnKind, description: string): ColumnDef {
  if (!ID.test(id)) throw new Error(`not a column id: ${id}`);
  return Object.freeze({ id, header, kind, description });
}

/** Columns whose values line up on the right in a text table. */
export function isNumeric(kind: ColumnKind): boolean {
  return kind === "amount" || kind === "count" || kind === "decimal" || kind === "percent";
}

/** Columns that can be summed for the totals. */
export function isSummable(kind: ColumnKind): boolean {
  return kind === "amount" || kind === "count";
}

export function sameColumn(a: ColumnDef, b: ColumnDef): boolean {
  return a.id === b.id && a.header === b.header && a.kind === b.kind;
}
