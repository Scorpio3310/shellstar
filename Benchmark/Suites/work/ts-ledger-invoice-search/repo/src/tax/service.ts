import { ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { compare, parseDecimal } from "../money/decimal.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import {
  asInput,
  has,
  optionalBoolean,
  optionalString,
  rejectUnknown,
  requireDecimal,
  requireString,
} from "../validation/fields.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import type { TaxRate } from "./tax-rate.ts";

export interface NewTaxRate {
  name: string;
  percent: string;
  country: string | null;
}

export function parseNewTaxRate(body: unknown): NewTaxRate {
  const input = asInput(body);
  rejectUnknown(input, ["name", "percent", "country"]);
  const percent = requireDecimal(input, "percent", { nonNegative: true });
  if (compare(parseDecimal(percent), parseDecimal("100")) > 0) throw new ValidationError("percent must be at most 100", "percent");
  if (parseDecimal(percent).scale > 4) throw new ValidationError("percent may have at most 4 decimals", "percent");
  const country = optionalString(input, "country", 2) ?? null;
  if (country !== null && !/^[A-Za-z]{2}$/.test(country)) throw new ValidationError("country must be a two-letter code", "country");
  return { name: requireString(input, "name", 100), percent, country: country?.toUpperCase() ?? null };
}

export function parseTaxRateChanges(body: unknown): { name?: string; active?: boolean } {
  const input = asInput(body);
  if (has(input, "percent")) {
    throw new ValidationError("A rate's percent cannot change once made; add a new rate instead", "percent");
  }
  rejectUnknown(input, ["name", "active"]);
  const changes: { name?: string; active?: boolean } = {};
  if (has(input, "name")) changes.name = requireString(input, "name", 100);
  const active = optionalBoolean(input, "active");
  if (active !== undefined) changes.active = active;
  return changes;
}

export class TaxRateService {
  readonly #deps: Deps;
  readonly repo: TaxRateRepository;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.repo = new TaxRateRepository(deps.store);
  }

  create(input: NewTaxRate): TaxRate {
    const rate: TaxRate = {
      id: this.#deps.ids.next("txr"),
      name: input.name,
      percent: input.percent,
      country: input.country,
      active: true,
      created_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.repo.insert(rate);
    new EventLog(this.#deps).record("tax_rate.created", rate.id, { name: rate.name, percent: rate.percent });
    return rate;
  }

  update(id: string, changes: { name?: string; active?: boolean }): TaxRate {
    const rate = { ...this.repo.require(id), ...changes };
    this.repo.update(rate);
    return rate;
  }

  list(includeInactive: boolean): TaxRate[] {
    return this.repo.all(includeInactive);
  }

  get(id: string): TaxRate {
    return this.repo.require(id);
  }
}
