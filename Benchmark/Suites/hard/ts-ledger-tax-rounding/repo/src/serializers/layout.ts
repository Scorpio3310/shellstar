import { scopeName } from "../preferences/preference.ts";
import type { ColumnPreference, LayoutScope } from "../preferences/preference.ts";
import type { ReportDefinition } from "../reports/report.ts";
import { layoutIds } from "../reports/columns/layout.ts";
import type { ReportLayout } from "../reports/columns/layout.ts";

export function serializePreference(preference: ColumnPreference): Record<string, unknown> {
  return {
    id: preference.id,
    object: "report_layout",
    report: preference.report,
    scope: preference.customer_id ?? "default",
    columns: preference.columns,
    hidden: preference.hidden,
    created_at: preference.created_at,
    updated_at: preference.updated_at,
  };
}

/**
 * A scope's layout of a report: what was saved for it (null if nothing was), and what a run for that scope
 * shows, which may come from the account's layout or the report itself.
 */
export function serializeLayout(definition: ReportDefinition, scope: LayoutScope, saved: ColumnPreference | null, layout: ReportLayout): Record<string, unknown> {
  return {
    object: "report_layout",
    report: definition.id,
    scope: scopeName(scope),
    saved: saved === null ? null : { id: saved.id, columns: saved.columns, hidden: saved.hidden, updated_at: saved.updated_at },
    source: layout.source,
    columns: layoutIds(layout),
  };
}
