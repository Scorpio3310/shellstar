import { escapeHtml } from "../../util/strings.ts";
import { isNumeric } from "../columns/column.ts";
import { textValue } from "../columns/cells.ts";
import { shownTotals, shownValues } from "../table.ts";
import type { ReportTable } from "../table.ts";
import { describeRun } from "./text-writer.ts";

/**
 * A report as an HTML fragment, for emails and for printing: a heading, what it covers, and a table with
 * the layout's columns, its rows and a totals row per currency in the footer. No styles of its own beyond
 * class names; whoever embeds it styles it.
 */
export function writeReportHtml(table: ReportTable): string {
  const columns = table.layout.columns;
  const cell = (tag: "td" | "th", index: number, content: string) =>
    `<${tag}${isNumeric(columns[index].kind) ? ' class="num"' : ""}>${escapeHtml(content)}</${tag}>`;
  const out: string[] = [];
  out.push(`<section class="report" data-report="${escapeHtml(table.definition.id)}">`);
  out.push(`<h2>${escapeHtml(table.definition.title)}</h2>`);
  out.push(`<p class="report-run">${escapeHtml(describeRun(table))}</p>`);
  out.push("<table>");
  out.push(`<thead><tr>${columns.map((column, index) => cell("th", index, column.header)).join("")}</tr></thead>`);
  out.push("<tbody>");
  if (table.rows.length === 0) {
    out.push(`<tr><td colspan="${columns.length}">Nothing to report.</td></tr>`);
  }
  for (const row of table.rows) {
    out.push(`<tr>${shownValues(table, row).map((value, index) => cell("td", index, textValue(columns[index], value))).join("")}</tr>`);
  }
  out.push("</tbody>");
  if (table.totals.length > 0 && table.rows.length > 0) {
    out.push("<tfoot>");
    for (const totals of table.totals) {
      const values = shownTotals(table, totals).map((value, index) => (index === 0 && value === null ? "Total" : textValue(columns[index], value)));
      out.push(`<tr>${values.map((value, index) => cell("th", index, value)).join("")}</tr>`);
    }
    out.push("</tfoot>");
  }
  out.push("</table>");
  out.push("</section>");
  return out.join("\n") + "\n";
}
