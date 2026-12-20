import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { optionalChoice, optionalParam } from "../http/query.ts";
import { json, noContent, text } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { REPORT_FORMATS, renderReport } from "../reports/output/formats.ts";
import { parseSavedReport } from "../reports/saved/validation.ts";
import { serializeSavedReport } from "../serializers/saved-report.ts";
import type { Services } from "../services.ts";
import { csvOptions } from "./reports.ts";

export function savedReportRoutes(router: Router, services: Services): void {
  const { savedReports } = services;

  router.get("/v1/saved_reports", (request) => {
    const page = parsePage(request.query);
    const result = savedReports.list({ report: optionalParam(request.query, "report") }, page);
    return json(200, pageBody(result.items.map(serializeSavedReport), page, result.total));
  });

  router.post("/v1/saved_reports", (request) => json(201, serializeSavedReport(savedReports.create(parseSavedReport(readJson(request))))));

  router.get("/v1/saved_reports/:id", (request) => json(200, serializeSavedReport(savedReports.get(request.params.id))));

  router.patch("/v1/saved_reports/:id", (request) => {
    const existing = savedReports.get(request.params.id);
    const input = parseSavedReport(readJson(request), savedReports.inputOf(existing));
    return json(200, serializeSavedReport(savedReports.update(existing.id, input)));
  });

  router.delete("/v1/saved_reports/:id", (request) => {
    savedReports.delete(request.params.id);
    return noContent();
  });

  /** Runs it now, in its own format unless `format` says otherwise. */
  router.get("/v1/saved_reports/:id/run", (request) => {
    const { saved, table } = savedReports.run(request.params.id);
    const rendered = renderReport(table, optionalChoice(request.query, "format", REPORT_FORMATS) ?? saved.format, csvOptions(request.query));
    const headers: Record<string, string> = {};
    if (rendered.fileName !== null) headers["content-disposition"] = `attachment; filename="${rendered.fileName}"`;
    return text(200, rendered.body, rendered.contentType, headers);
  });
}
