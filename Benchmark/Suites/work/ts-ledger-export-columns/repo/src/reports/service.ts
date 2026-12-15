import { NotFoundError } from "../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../util/dates.ts";
import type { Deps } from "../deps.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { PreferenceService } from "../preferences/service.ts";
import { REPORTS } from "./definitions/index.ts";
import { createColumnRegistry } from "./columns/registry.ts";
import type { ColumnRegistry } from "./columns/registry.ts";
import { resolveLayout } from "./columns/layout.ts";
import type { ReportLayout } from "./columns/layout.ts";
import { reportParams } from "./params.ts";
import type { RawReportParams } from "./params.ts";
import { ReportSource } from "./source.ts";
import { buildTable } from "./table.ts";
import type { ReportTable } from "./table.ts";
import type { ReportDefinition, ReportParams } from "./report.ts";

/**
 * Runs reports: finds the definition, checks the parameters, makes the rows, chooses the layout and puts
 * them together into a table the writers take. Reports only read the store.
 */
export class ReportService {
  readonly registry: ColumnRegistry;
  readonly #definitions: ReadonlyMap<string, ReportDefinition>;
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly #preferences: PreferenceService;

  constructor(deps: Deps, invoices: InvoiceService, preferences: PreferenceService, definitions: readonly ReportDefinition[] = REPORTS) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.#preferences = preferences;
    this.registry = createColumnRegistry(definitions);
    this.#definitions = new Map(definitions.map((definition) => [definition.id, definition]));
  }

  list(): ReportDefinition[] {
    return [...this.#definitions.values()];
  }

  definition(id: string): ReportDefinition {
    const found = this.#definitions.get(id);
    if (!found) throw new NotFoundError("report", id);
    return found;
  }

  /** Today, as the ledger's clock has it. */
  today(): string {
    return toIsoDate(this.#deps.clock.now());
  }

  params(definition: ReportDefinition, raw: RawReportParams): ReportParams {
    return reportParams(definition, raw, this.today(), (id) => this.#deps.store.customers.get(id) !== undefined);
  }

  /** The layout a run for this customer (or for everyone, with null) would use. */
  layoutFor(definition: ReportDefinition, customerId: string | null): ReportLayout {
    return resolveLayout(definition, this.registry, this.#preferences.forRun(definition, customerId));
  }

  run(id: string, raw: RawReportParams): ReportTable {
    const definition = this.definition(id);
    const params = this.params(definition, raw);
    const source = new ReportSource(this.#deps.store, this.#invoices);
    const rows = definition.rows(source, params);
    const layout = this.layoutFor(definition, params.customerId);
    return buildTable(definition, this.registry, params, layout, rows, toIsoInstant(this.#deps.clock.now()));
  }
}
