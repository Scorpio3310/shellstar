import { serializeReport } from "../../serializers/report.ts";
import type { ReportTable } from "../table.ts";
import { csvFileName, writeReportCsv } from "./csv-writer.ts";
import { DEFAULT_CSV } from "./csv-dialect.ts";
import type { CsvOptions } from "./csv-dialect.ts";
import { writeReportHtml } from "./html-writer.ts";
import { writeReportText } from "./text-writer.ts";

export type ReportFormat = "json" | "csv" | "text" | "html";

export const REPORT_FORMATS: readonly ReportFormat[] = ["json", "csv", "text", "html"];

export function isReportFormat(text: string): text is ReportFormat {
  return (REPORT_FORMATS as readonly string[]).includes(text);
}

export interface RenderedReport {
  contentType: string;
  body: string;
  /** The name a download is offered as; CSV only. */
  fileName: string | null;
}

/** A report written in one of the formats. All of them show the layout's columns, in its order. */
export function renderReport(table: ReportTable, format: ReportFormat, csv: CsvOptions = DEFAULT_CSV): RenderedReport {
  switch (format) {
    case "csv":
      return { contentType: "text/csv; charset=utf-8", body: writeReportCsv(table, csv), fileName: csvFileName(table) };
    case "text":
      return { contentType: "text/plain; charset=utf-8", body: writeReportText(table), fileName: null };
    case "html":
      return { contentType: "text/html; charset=utf-8", body: writeReportHtml(table), fileName: null };
    case "json":
      return { contentType: "application/json; charset=utf-8", body: JSON.stringify(serializeReport(table)), fileName: null };
  }
}
