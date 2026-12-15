import { longDate } from "../../util/dates.ts";
import { padLeft, padRight } from "../../util/strings.ts";
import { isNumeric } from "../columns/column.ts";
import { textValue } from "../columns/cells.ts";
import { shownTotals, shownValues } from "../table.ts";
import type { ReportTable } from "../table.ts";

/** How a text table says what the report covers: "As of 31 Mar 2026", "1 Jan 2026 to 31 Mar 2026". */
export function describeRun(table: ReportTable): string {
  const { params, definition } = table;
  const parts: string[] = [];
  if (definition.params.includes("period") && params.from !== null && params.to !== null) {
    parts.push(`${longDate(params.from)} to ${longDate(params.to)}`);
  } else {
    parts.push(`As of ${longDate(params.asOf)}`);
  }
  if (params.customerId !== null) parts.push(`customer ${params.customerId}`);
  if (params.currency !== null) parts.push(`in ${params.currency}`);
  return parts.join(", ");
}

/**
 * A report as a text table for terminals and emails: the title, what it covers, the column headers,
 * the rows, and a totals line per currency. Numbers line up on the right.
 */
export function writeReportText(table: ReportTable): string {
  const columns = table.layout.columns;
  const header = columns.map((column) => column.header);
  const body = table.rows.map((row) => shownValues(table, row).map((value, index) => textValue(columns[index], value)));
  const totals = table.totals.map((row) =>
    shownTotals(table, row).map((value, index) => (index === 0 && value === null ? "Total" : textValue(columns[index], value))),
  );
  const widths = columns.map((_, index) => Math.max(header[index].length, ...body.map((cells) => cells[index].length), ...totals.map((cells) => cells[index].length)));
  const line = (cells: readonly string[]) =>
    cells
      .map((cell, index) => (isNumeric(columns[index].kind) ? padLeft(cell, widths[index]) : padRight(cell, widths[index])))
      .join("  ")
      .trimEnd();
  const out = [table.definition.title, describeRun(table), "", line(header), widths.map((width) => "-".repeat(width)).join("  ")];
  if (body.length === 0) out.push("(nothing to report)");
  for (const cells of body) out.push(line(cells));
  if (totals.length > 0 && body.length > 0) {
    out.push(widths.map((width) => "=".repeat(width)).join("  "));
    for (const cells of totals) out.push(line(cells));
  }
  return out.join("\n") + "\n";
}
