import { toDecimalString } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { amountCell } from "../../export/csv.ts";
import type { Cell } from "../../export/csv.ts";
import type { CellValue } from "../report.ts";
import type { ColumnDef } from "./column.ts";

/**
 * How a cell's value is written, by the kind of its column. One place for it, so that a date reads the
 * same in the JSON, the text table and the CSV, and an amount always has its currency's decimals.
 */

export function isMoney(value: CellValue): value is Money {
  return typeof value === "object" && value !== null && "minor" in value && "currency" in value;
}

function wrongKind(column: ColumnDef, value: CellValue): Error {
  return new Error(`report column ${column.id} (${column.kind}) cannot hold ${JSON.stringify(value)}`);
}

/** A value for JSON: amounts and decimals as strings, counts as numbers, empty cells as null. */
export function jsonValue(column: ColumnDef, value: CellValue): string | number | null {
  if (value === null) return null;
  switch (column.kind) {
    case "amount":
      if (!isMoney(value)) throw wrongKind(column, value);
      return toDecimalString(value);
    case "count":
      if (typeof value !== "number") throw wrongKind(column, value);
      return value;
    default:
      if (typeof value !== "string") throw wrongKind(column, value);
      return value;
  }
}

/** A value for a text table: what JSON has, as text; percentages with a % sign. */
export function textValue(column: ColumnDef, value: CellValue): string {
  const plain = jsonValue(column, value);
  if (plain === null) return "";
  if (column.kind === "percent") return `${plain}%`;
  return String(plain);
}

/**
 * A value for CSV. Amounts are cells of their own kind, so that `export/csv.ts` never defuses a negative
 * amount as if it were a formula; counts stay numbers.
 */
export function csvValue(column: ColumnDef, value: CellValue): Cell {
  const plain = jsonValue(column, value);
  if (plain === null) return null;
  if (column.kind === "amount") return amountCell(plain as string);
  if (column.kind === "decimal" || column.kind === "percent") return amountCell(plain as string);
  return plain;
}
