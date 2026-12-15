import { availableColumns } from "../report.ts";
import type { ReportDefinition } from "../report.ts";
import { COMMON_COLUMNS } from "./common.ts";
import { sameColumn } from "./column.ts";
import type { ColumnDef } from "./column.ts";

export class UnknownColumnError extends Error {
  readonly column: string;
  constructor(column: string) {
    super(`Unknown report column: ${column}`);
    this.name = "UnknownColumnError";
    this.column = column;
  }
}

/**
 * Every report column by id. The shared columns are registered first, then each report's own; a report
 * that names a column nobody registered, or registers one that clashes with another of the same id, is
 * refused when the registry is built, which is when the app starts.
 */
export class ColumnRegistry {
  readonly #columns = new Map<string, ColumnDef>();

  register(...columns: readonly ColumnDef[]): this {
    for (const column of columns) {
      const existing = this.#columns.get(column.id);
      if (existing && !sameColumn(existing, column)) {
        throw new Error(`report column ${column.id} is registered twice, as "${existing.header}" and "${column.header}"`);
      }
      this.#columns.set(column.id, column);
    }
    return this;
  }

  has(id: string): boolean {
    return this.#columns.has(id);
  }

  get(id: string): ColumnDef | undefined {
    return this.#columns.get(id);
  }

  require(id: string): ColumnDef {
    const found = this.#columns.get(id);
    if (!found) throw new UnknownColumnError(id);
    return found;
  }

  ids(): string[] {
    return [...this.#columns.keys()].sort();
  }

  /** Every column a report can show, its default ones first, as its rows hold them. */
  forReport(definition: ReportDefinition): ColumnDef[] {
    return availableColumns(definition).map((id) => this.require(id));
  }

  /** The report's default columns, in their order. */
  defaultsFor(definition: ReportDefinition): ColumnDef[] {
    return definition.columns.map((id) => this.require(id));
  }
}

/** The registry for a set of reports, checked: every column a report names exists, and none twice. */
export function createColumnRegistry(definitions: readonly ReportDefinition[]): ColumnRegistry {
  const registry = new ColumnRegistry().register(...COMMON_COLUMNS);
  for (const definition of definitions) registry.register(...(definition.ownColumns ?? []));
  for (const definition of definitions) {
    const ids = availableColumns(definition);
    const seen = new Set<string>();
    for (const id of ids) {
      if (seen.has(id)) throw new Error(`${definition.id}: column ${id} is listed twice`);
      seen.add(id);
      if (!registry.has(id)) throw new Error(`${definition.id}: column ${id} is not registered`);
    }
    for (const id of definition.totals) {
      if (!seen.has(id)) throw new Error(`${definition.id}: total ${id} is not one of its columns`);
      const kind = registry.require(id).kind;
      if (kind !== "amount" && kind !== "count") throw new Error(`${definition.id}: total ${id} is a ${kind}, not an amount or a count`);
    }
  }
  return registry;
}
