import { writeFile } from "node:fs/promises";
import { renderReport, isReportFormat, REPORT_FORMATS } from "../reports/output/formats.ts";
import type { ReportFormat } from "../reports/output/formats.ts";
import { DEFAULT_CSV, DELIMITER_NAMES, delimiterNamed } from "../reports/output/csv-dialect.ts";
import type { CsvOptions } from "../reports/output/csv-dialect.ts";
import type { ReportTable } from "../reports/table.ts";
import type { RawReportParams } from "../reports/params.ts";
import { availableColumns } from "../reports/report.ts";
import { layoutIds } from "../reports/columns/layout.ts";
import { parseScope, scopeName } from "../preferences/preference.ts";
import type { LayoutScope } from "../preferences/preference.ts";
import { parseLayout } from "../preferences/validation.ts";
import { table, UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

export interface ReportOptions {
  asOf?: string;
  from?: string;
  to?: string;
  customer?: string;
  currency?: string;
  format?: string;
  out?: string;
  columns?: string;
  hidden?: string;
  reset?: boolean;
  delimiter?: string;
  bom?: boolean;
}

function list(text: string | undefined): string[] | undefined {
  if (text === undefined) return undefined;
  return text
    .split(",")
    .map((id) => id.trim())
    .filter((id) => id !== "");
}

/**
 * `ledger report list`, `ledger report columns ID`, `ledger report layout ID [--customer C] [--columns a,b]
 * [--hidden c] [--reset]`, and `ledger report ID [--as-of D] [--from D] [--to D] [--customer C]
 * [--currency X] [--format text|csv|json|html] [--delimiter comma|semicolon|tab] [--bom] [--out FILE]`, and
 * `ledger report saved [ID]` to list saved reports or run one, and `ledger report deliver` to send the
 * subscriptions that are due.
 */
export async function reportCommand(context: CliContext, sub: string | undefined, third: string | undefined, options: ReportOptions): Promise<number> {
  if (sub === undefined) throw new UsageError("report what? list, columns ID, layout ID, or a report's id");
  if (sub === "list") return listReports(context);
  if (sub === "columns") return listColumns(context, third);
  if (sub === "layout") return await layoutCommand(context, third, options);
  if (sub === "saved") return await savedCommand(context, third, options);
  if (sub === "deliver") return await deliverCommand(context, third);
  if (third !== undefined) throw new UsageError(`report ${sub} takes no more arguments`);
  return await runReport(context, sub, options);
}

function listReports(context: CliContext): number {
  const reports = context.services.reports.list();
  context.io.out(table(["report", "title", "takes"], reports.map((definition) => [definition.id, definition.title, definition.params.join(", ")])));
  return 0;
}

function listColumns(context: CliContext, id: string | undefined): number {
  if (id === undefined) throw new UsageError("report columns needs a report's id");
  const { reports } = context.services;
  const definition = reports.definition(id);
  const rows = availableColumns(definition).map((columnId) => {
    const column = reports.registry.require(columnId);
    return [column.id, column.header, column.kind, definition.columns.includes(column.id) ? "default" : "optional"];
  });
  context.io.out(table(["column", "header", "kind", "shown"], rows));
  return 0;
}

async function layoutCommand(context: CliContext, id: string | undefined, options: ReportOptions): Promise<number> {
  if (id === undefined) throw new UsageError("report layout needs a report's id");
  const { reports, preferences } = context.services;
  const definition = reports.definition(id);
  let scope: LayoutScope = { kind: "account" };
  if (options.customer !== undefined) {
    const parsed = parseScope(options.customer);
    if (parsed === null) throw new UsageError("--customer must be a customer id");
    scope = parsed;
  }
  const customerId = scope.kind === "customer" ? scope.customerId : null;
  if (options.reset) {
    if (options.columns !== undefined || options.hidden !== undefined) throw new UsageError("--reset takes no --columns or --hidden");
    const removed = preferences.reset(definition, scope);
    await context.store.save();
    context.io.err(removed ? `Removed the ${scopeName(scope)} layout of ${definition.id}.\n` : `${definition.id} had no ${scopeName(scope)} layout.\n`);
  } else if (options.columns !== undefined || options.hidden !== undefined) {
    preferences.save(definition, scope, parseLayout({ columns: list(options.columns), hidden: list(options.hidden) }, definition));
    await context.store.save();
  }
  const layout = reports.layoutFor(definition, customerId);
  context.io.out(`${definition.id} (${layout.source} layout): ${layoutIds(layout).join(", ")}\n`);
  return 0;
}

function formatOption(options: ReportOptions, fallback: ReportFormat): ReportFormat {
  if (options.format === undefined) return fallback;
  if (!isReportFormat(options.format)) throw new UsageError(`--format must be one of ${REPORT_FORMATS.join(", ")}`);
  return options.format;
}

function csvOption(options: ReportOptions): CsvOptions {
  let delimiter = DEFAULT_CSV.delimiter;
  if (options.delimiter !== undefined) {
    const found = delimiterNamed(options.delimiter);
    if (found === undefined) throw new UsageError(`--delimiter must be one of ${DELIMITER_NAMES.join(", ")}`);
    delimiter = found;
  }
  return { delimiter, bom: options.bom ?? false };
}

async function write(context: CliContext, table: ReportTable, format: ReportFormat, options: ReportOptions): Promise<number> {
  const rendered = renderReport(table, format, csvOption(options));
  const body = format === "json" ? rendered.body + "\n" : rendered.body;
  if (options.out) {
    await writeFile(options.out, body, "utf8");
    context.io.err(`Wrote ${options.out}\n`);
  } else {
    context.io.out(body);
  }
  return 0;
}

async function savedCommand(context: CliContext, id: string | undefined, options: ReportOptions): Promise<number> {
  const { savedReports } = context.services;
  if (id === undefined) {
    const saved = savedReports.list({}, { offset: 0, limit: 1000 }).items;
    if (saved.length === 0) {
      context.io.out("No saved reports.\n");
      return 0;
    }
    const when = (s: (typeof saved)[number]) => s.period ?? (s.from !== null ? `${s.from}..${s.to}` : (s.as_of ?? "today"));
    context.io.out(table(["id", "name", "report", "when", "format"], saved.map((s) => [s.id, s.name, s.report, when(s), s.format])));
    return 0;
  }
  const { saved, table: report } = savedReports.run(id);
  return await write(context, report, formatOption(options, saved.format), options);
}

/** Makes the deliveries of the subscriptions that are due. Run it from cron, daily or more often. */
async function deliverCommand(context: CliContext, extra: string | undefined): Promise<number> {
  if (extra !== undefined) throw new UsageError("report deliver takes no arguments");
  const made = context.services.subscriptions.deliverDue();
  await context.store.save();
  const subscriptions = new Set(made.map((delivery) => delivery.subscription_id)).size;
  context.io.out(made.length === 0 ? "No reports were due.\n" : `${made.length === 1 ? "1 report" : `${made.length} reports`} made for delivery, from ${subscriptions === 1 ? "1 subscription" : `${subscriptions} subscriptions`}.\n`);
  return 0;
}

async function runReport(context: CliContext, id: string, options: ReportOptions): Promise<number> {
  const format = formatOption(options, "text");
  const raw: RawReportParams = {};
  if (options.asOf !== undefined) raw.as_of = options.asOf;
  if (options.from !== undefined) raw.from = options.from;
  if (options.to !== undefined) raw.to = options.to;
  if (options.customer !== undefined) raw.customer = options.customer;
  if (options.currency !== undefined) raw.currency = options.currency;
  return await write(context, context.services.reports.run(id, raw), format, options);
}
