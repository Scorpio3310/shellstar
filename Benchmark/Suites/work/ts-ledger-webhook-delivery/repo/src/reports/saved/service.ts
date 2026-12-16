import { ConflictError } from "../../util/errors.ts";
import { toIsoInstant } from "../../util/dates.ts";
import type { Deps } from "../../deps.ts";
import type { PageRequest, PageResult } from "../../store/page.ts";
import { SavedReportRepository } from "../../store/saved-reports-repo.ts";
import { resolvePeriod } from "../periods.ts";
import type { RawReportParams } from "../params.ts";
import type { ReportService } from "../service.ts";
import type { ReportTable } from "../table.ts";
import type { SavedReport } from "./saved-report.ts";
import { checkSavedReport } from "./validation.ts";
import type { SavedReportInput } from "./validation.ts";

/** Saved reports: kept parameters for reports people run again and again. */
export class SavedReportService {
  readonly repo: SavedReportRepository;
  readonly #deps: Deps;
  readonly #reports: ReportService;

  constructor(deps: Deps, reports: ReportService) {
    this.#deps = deps;
    this.#reports = reports;
    this.repo = new SavedReportRepository(deps.store);
  }

  #check(input: SavedReportInput): SavedReportInput {
    const definition = this.#reports.definition(input.report);
    return checkSavedReport(input, definition, (id) => this.#deps.store.customers.get(id) !== undefined);
  }

  #nameFree(name: string, except: string | null): void {
    const taken = this.repo.findByName(name);
    if (taken && taken.id !== except) throw new ConflictError("name_taken", `A saved report is already called ${taken.name}`);
  }

  create(input: SavedReportInput): SavedReport {
    const checked = this.#check(input);
    this.#nameFree(checked.name, null);
    const now = toIsoInstant(this.#deps.clock.now());
    const saved: SavedReport = { id: this.#deps.ids.next("srp"), ...checked, created_at: now, updated_at: now };
    this.repo.insert(saved);
    return saved;
  }

  get(id: string): SavedReport {
    return this.repo.require(id);
  }

  list(filter: { report?: string }, page: PageRequest): PageResult<SavedReport> {
    return this.repo.list(filter, page);
  }

  /** The saved report as it would be with these fields, for `update`. */
  inputOf(saved: SavedReport): SavedReportInput {
    const { id: _id, created_at: _created, updated_at: _updated, ...input } = saved;
    return input;
  }

  update(id: string, input: SavedReportInput): SavedReport {
    const existing = this.repo.require(id);
    const checked = this.#check(input);
    this.#nameFree(checked.name, id);
    const updated: SavedReport = { ...existing, ...checked, updated_at: toIsoInstant(this.#deps.clock.now()) };
    this.repo.update(updated);
    return updated;
  }

  delete(id: string): void {
    this.repo.require(id);
    this.repo.delete(id);
  }

  /** The parameters a run of the saved report uses today. */
  paramsFor(saved: SavedReport): RawReportParams {
    const raw: RawReportParams = {};
    if (saved.as_of !== null) raw.as_of = saved.as_of;
    if (saved.period !== null) {
      const period = resolvePeriod(saved.period, saved.as_of ?? this.#reports.today());
      raw.from = period.from;
      raw.to = period.to;
    } else if (saved.from !== null && saved.to !== null) {
      raw.from = saved.from;
      raw.to = saved.to;
    }
    if (saved.customer_id !== null) raw.customer = saved.customer_id;
    if (saved.currency !== null) raw.currency = saved.currency;
    return raw;
  }

  run(id: string): { saved: SavedReport; table: ReportTable } {
    const saved = this.repo.require(id);
    return { saved, table: this.#reports.run(saved.report, this.paramsFor(saved)) };
  }
}
