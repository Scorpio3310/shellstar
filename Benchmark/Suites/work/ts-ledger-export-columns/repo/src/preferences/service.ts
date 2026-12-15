import { NotFoundError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { PreferenceRepository } from "../store/preferences-repo.ts";
import type { Deps } from "../deps.ts";
import type { ReportDefinition } from "../reports/report.ts";
import type { ColumnPreference, LayoutScope } from "./preference.ts";
import type { LayoutInput } from "./validation.ts";

/**
 * Column layouts: saving, reading and resetting them, and choosing the one a run of a report uses. The
 * layout is chosen here and applied in `reports/columns/layout.ts`.
 */
export class PreferenceService {
  readonly repo: PreferenceRepository;
  readonly #deps: Deps;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.repo = new PreferenceRepository(deps.store);
  }

  /** Saves a layout, replacing the one the scope had. A customer's layout needs the customer to exist. */
  save(definition: ReportDefinition, scope: LayoutScope, input: LayoutInput): ColumnPreference {
    if (scope.kind === "customer" && !this.#deps.store.customers.get(scope.customerId)) {
      throw new NotFoundError("customer", scope.customerId);
    }
    const now = toIsoInstant(this.#deps.clock.now());
    const existing = this.repo.find(definition.id, scope);
    if (existing) {
      const updated: ColumnPreference = { ...existing, columns: [...input.columns], hidden: [...input.hidden], updated_at: now };
      this.repo.update(updated);
      return updated;
    }
    const preference: ColumnPreference = {
      id: this.#deps.ids.next("lay"),
      report: definition.id,
      customer_id: scope.kind === "customer" ? scope.customerId : null,
      columns: [...input.columns],
      hidden: [...input.hidden],
      created_at: now,
      updated_at: now,
    };
    this.repo.insert(preference);
    return preference;
  }

  /** The layout saved for exactly this scope, if any. */
  get(definition: ReportDefinition, scope: LayoutScope): ColumnPreference | null {
    return this.repo.find(definition.id, scope) ?? null;
  }

  /** Removes a scope's layout, so the report falls back to the account's or its own. False if there was none. */
  reset(definition: ReportDefinition, scope: LayoutScope): boolean {
    const existing = this.repo.find(definition.id, scope);
    return existing ? this.repo.delete(existing.id) : false;
  }

  /**
   * The layout a run of a report uses: the customer's own when the run is for one customer and they have
   * one, else the account's default layout, else none (the report's own columns).
   */
  forRun(definition: ReportDefinition, customerId: string | null): ColumnPreference | null {
    if (customerId !== null) {
      const own = this.repo.find(definition.id, { kind: "customer", customerId });
      if (own) return own;
    }
    return this.repo.find(definition.id, { kind: "account" }) ?? null;
  }
}
