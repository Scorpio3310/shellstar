import { NotFoundError } from "../util/errors.ts";
import type { Store } from "./store.ts";
import type { TaxRate } from "../tax/tax-rate.ts";

export class TaxRateRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(id: string): TaxRate | undefined {
    return this.#store.taxRates.get(id);
  }

  require(id: string): TaxRate {
    const rate = this.find(id);
    if (!rate) throw new NotFoundError("tax rate", id);
    return rate;
  }

  /** Every rate, inactive ones too: an invoice keeps the rate it was made with. */
  byId(): Map<string, TaxRate> {
    return new Map(this.#store.taxRates.all().map((rate) => [rate.id, rate]));
  }

  all(includeInactive = false): TaxRate[] {
    return this.#store.taxRates
      .all()
      .filter((rate) => includeInactive || rate.active)
      .sort((a, b) => a.name.localeCompare(b.name, "en") || (a.id < b.id ? -1 : 1));
  }

  insert(rate: TaxRate): void {
    this.#store.taxRates.insert(rate);
  }

  update(rate: TaxRate): void {
    this.#store.taxRates.update(rate);
  }
}
