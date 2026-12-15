import type { Cell } from "../../export/csv.ts";
import { csvValue } from "../columns/cells.ts";
import { availableColumns } from "../report.ts";
import type { ReportTable } from "../table.ts";
import { DEFAULT_CSV, dialectLine } from "./csv-dialect.ts";
import type { CsvOptions } from "./csv-dialect.ts";

const BOM = "﻿";

/**
 * A report as CSV, for spreadsheets and bookkeeping imports: a heading row of column ids, then one line per
 * row, in the layout's columns and order. RFC 4180 with CRLF, as the other exports (`export/csv.ts`),
 * unless the options ask for another delimiter.
 *
 * There is no totals line: a sheet sums its own columns, and a totals line in the middle of the data
 * breaks imports. Exports of a year can be tens of thousands of rows, so the cells are taken from each row
 * by position rather than by building a record for every row. A row holds one cell for every column the
 * report has, in the report's own order, so each shown column's position is looked up by its id, once.
 */
export function writeReportCsv(table: ReportTable, options: CsvOptions = DEFAULT_CSV): string {
  const { columns } = table.layout;
  const positionOf = new Map(availableColumns(table.definition).map((id, position) => [id, position]));
  const positions = columns.map((column) => positionOf.get(column.id) ?? -1);
  const lines: string[] = [dialectLine(columns.map((column) => column.id), options.delimiter)];
  for (const row of table.rows) {
    const cells: Cell[] = new Array(columns.length);
    for (let index = 0; index < columns.length; index += 1) {
      const position = positions[index];
      cells[index] = csvValue(columns[index], position === -1 ? null : (row.cells[position] ?? null));
    }
    lines.push(dialectLine(cells, options.delimiter));
  }
  return (options.bom ? BOM : "") + lines.join("");
}

/** The file name an export is offered as: the report and its date or period, `aged-receivables-2026-03-31.csv`. */
export function csvFileName(table: ReportTable): string {
  const { params, definition } = table;
  const when = definition.params.includes("period") && params.from !== null && params.to !== null ? `${params.from}_${params.to}` : params.asOf;
  const who = params.customerId === null ? "" : `-${params.customerId}`;
  return `${definition.id}${who}-${when}.csv`;
}
