import { availableColumns } from "../report.ts";
import type { ReportDefinition } from "../report.ts";
import type { ColumnPreference } from "../../preferences/preference.ts";
import type { ColumnRegistry } from "./registry.ts";
import type { ColumnDef } from "./column.ts";

/** Where a layout came from: a customer's own, the account's default, or the report's own columns. */
export type LayoutSource = "customer" | "account" | "report";

/**
 * The columns one run of a report shows. Every writer (JSON, text, CSV) shows exactly these, in this
 * order: a layout is how a report looks, whatever it is written as.
 */
export interface ReportLayout {
  readonly report: string;
  readonly source: LayoutSource;
  /** The columns shown, in the order they are shown. */
  readonly columns: readonly ColumnDef[];
  /**
   * For each shown column, where its value sits in a row's cells. Rows keep the report's own order of
   * columns (`availableColumns`), so this is how a writer that streams rows by position finds a value.
   */
  readonly sources: readonly number[];
}

/** The columns a layout shows, in order: the ones it names first, then the report's other default columns. */
export function orderedColumns(definition: ReportDefinition, preference: ColumnPreference): string[] {
  const available = availableColumns(definition);
  // A layout saved before a release that dropped a column still works: names that are gone are passed over.
  const named = preference.columns.filter((id, index) => available.includes(id) && preference.columns.indexOf(id) === index);
  const rest = definition.columns.filter((id) => !named.includes(id));
  return [...named, ...rest];
}

/**
 * The layout of a report: the report's own columns when there is no preference, or the preference's
 * order with its hidden columns left out. A preference that would leave nothing to show is ignored.
 */
export function resolveLayout(definition: ReportDefinition, registry: ColumnRegistry, preference: ColumnPreference | null): ReportLayout {
  const available = availableColumns(definition);
  if (preference !== null) {
    const ordered = orderedColumns(definition, preference);
    const hidden = new Set(preference.hidden);
    const shown = ordered.filter((id) => !hidden.has(id));
    if (shown.length > 0) {
      return {
        report: definition.id,
        source: preference.customer_id === null ? "account" : "customer",
        columns: shown.map((id) => registry.require(id)),
        sources: shown.map((id) => definition.columns.indexOf(id)),
      };
    }
  }
  return {
    report: definition.id,
    source: "report",
    columns: definition.columns.map((id) => registry.require(id)),
    sources: definition.columns.map((id) => available.indexOf(id)),
  };
}

/** The ids of a layout's columns, in order. */
export function layoutIds(layout: ReportLayout): string[] {
  return layout.columns.map((column) => column.id);
}
