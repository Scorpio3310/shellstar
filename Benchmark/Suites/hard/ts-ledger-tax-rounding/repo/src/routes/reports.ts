import { booleanParam, optionalChoice } from "../http/query.ts";
import { invalidParameter } from "../http/errors.ts";
import { json, text } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import type { RawReportParams } from "../reports/params.ts";
import { REPORT_FORMATS, renderReport } from "../reports/output/formats.ts";
import { DEFAULT_CSV, DELIMITER_NAMES, delimiterNamed } from "../reports/output/csv-dialect.ts";
import type { CsvOptions } from "../reports/output/csv-dialect.ts";
import { serializeColumns, serializeDefinition } from "../serializers/report.ts";
import type { Services } from "../services.ts";

const QUERY_PARAMS = ["as_of", "from", "to", "customer", "currency"] as const;

/** The report parameters a query string carries. Empty values count as absent. */
export function rawParams(query: URLSearchParams): RawReportParams {
  const raw: RawReportParams = {};
  for (const name of QUERY_PARAMS) {
    const value = query.get(name);
    if (value !== null && value !== "") raw[name] = value;
  }
  return raw;
}

/** `delimiter=comma|semicolon|tab` and `bom=true` for CSV. */
export function csvOptions(query: URLSearchParams): CsvOptions {
  const name = query.get("delimiter");
  let delimiter = DEFAULT_CSV.delimiter;
  if (name !== null && name !== "") {
    const found = delimiterNamed(name);
    if (found === undefined) throw invalidParameter("delimiter", `delimiter must be one of ${DELIMITER_NAMES.join(", ")}`);
    delimiter = found;
  }
  return { delimiter, bom: booleanParam(query, "bom") };
}

export function reportRoutes(router: Router, services: Services): void {
  const { reports } = services;

  router.get("/v1/reports", () => json(200, { data: reports.list().map(serializeDefinition) }));

  router.get("/v1/reports/:id", (request) => {
    const format = optionalChoice(request.query, "format", REPORT_FORMATS) ?? "json";
    const table = reports.run(request.params.id, rawParams(request.query));
    const rendered = renderReport(table, format, csvOptions(request.query));
    const headers: Record<string, string> = {};
    if (rendered.fileName !== null) headers["content-disposition"] = `attachment; filename="${rendered.fileName}"`;
    return text(200, rendered.body, rendered.contentType, headers);
  });

  router.get("/v1/reports/:id/columns", (request) => {
    const definition = reports.definition(request.params.id);
    return json(200, { data: serializeColumns(definition, reports.registry) });
  });
}
