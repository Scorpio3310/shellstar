import { ValidationError } from "../util/errors.ts";
import { asInput, has, rejectUnknown } from "../validation/fields.ts";
import { availableColumns } from "../reports/report.ts";
import type { ReportDefinition } from "../reports/report.ts";

/** A layout as a client sends it: `{"columns": [...], "hidden": [...]}`, either list may be left out. */
export interface LayoutInput {
  columns: string[];
  hidden: string[];
}

export const MAX_LAYOUT_COLUMNS = 40;

function idList(input: Record<string, unknown>, field: string): string[] {
  if (!has(input, field)) return [];
  const value = input[field];
  if (!Array.isArray(value)) throw new ValidationError(`${field} must be a list of column ids`, field);
  if (value.length > MAX_LAYOUT_COLUMNS) throw new ValidationError(`${field} may name at most ${MAX_LAYOUT_COLUMNS} columns`, field);
  const ids: string[] = [];
  for (const item of value) {
    if (typeof item !== "string" || item.trim() === "") throw new ValidationError(`${field} must be a list of column ids`, field);
    const id = item.trim();
    if (ids.includes(id)) throw new ValidationError(`${field} names ${id} twice`, field);
    ids.push(id);
  }
  return ids;
}

/**
 * Reads and checks a layout for a report. Every column it names must be one of the report's; a column
 * may not be both ordered and hidden; and the layout must leave at least one column to show.
 */
export function parseLayout(body: unknown, definition: ReportDefinition): LayoutInput {
  const input = asInput(body);
  rejectUnknown(input, ["columns", "hidden"]);
  const columns = idList(input, "columns");
  const hidden = idList(input, "hidden");
  const available = availableColumns(definition);
  for (const id of columns) {
    if (!available.includes(id)) throw new ValidationError(`${definition.id} has no column ${id}`, "columns");
  }
  for (const id of hidden) {
    if (!available.includes(id)) throw new ValidationError(`${definition.id} has no column ${id}`, "hidden");
    if (columns.includes(id)) throw new ValidationError(`${id} cannot be both shown and hidden`, "hidden");
  }
  const shown = new Set([...columns, ...definition.columns]);
  for (const id of hidden) shown.delete(id);
  if (shown.size === 0) throw new ValidationError("A layout must leave at least one column to show", "hidden");
  return { columns, hidden };
}
