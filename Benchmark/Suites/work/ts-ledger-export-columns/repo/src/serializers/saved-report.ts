import type { SavedReport } from "../reports/saved/saved-report.ts";

export function serializeSavedReport(saved: SavedReport): Record<string, unknown> {
  return {
    id: saved.id,
    object: "saved_report",
    name: saved.name,
    report: saved.report,
    period: saved.period,
    from: saved.from,
    to: saved.to,
    as_of: saved.as_of,
    customer: saved.customer_id,
    currency: saved.currency,
    format: saved.format,
    created_at: saved.created_at,
    updated_at: saved.updated_at,
  };
}
