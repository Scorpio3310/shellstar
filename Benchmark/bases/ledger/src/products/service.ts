import { NotFoundError, ValidationError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { isDecimalText, parseDecimal, sign } from "../money/decimal.ts";
import { isSupportedCurrency } from "../money/currency.ts";
import { newestFirst, paginate } from "../store/page.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import { asInput, has, optionalBoolean, optionalString, rejectUnknown, requireString } from "../validation/fields.ts";
import type { Input } from "../validation/fields.ts";
import type { Deps } from "../deps.ts";
import type { Product } from "./product.ts";

export interface NewProduct {
  name: string;
  description: string | null;
  unit_label: string | null;
  prices: Record<string, string>;
  tax_rate_id: string | null;
}

export type ProductChanges = Partial<NewProduct> & { active?: boolean };

function readPrices(input: Input): Record<string, string> {
  const raw = input.prices;
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    throw new ValidationError('prices must be an object of currency codes and prices, such as {"USD": "140.00"}', "prices");
  }
  const prices: Record<string, string> = {};
  for (const [code, value] of Object.entries(raw as Record<string, unknown>)) {
    const currency = code.toUpperCase();
    if (!isSupportedCurrency(currency)) throw new ValidationError(`Unsupported currency: ${code}`, `prices.${code}`);
    if (typeof value !== "string" || !isDecimalText(value) || sign(parseDecimal(value)) < 0 || parseDecimal(value).scale > 6) {
      throw new ValidationError(`prices.${code} must be a price in a string, such as "140.00"`, `prices.${code}`);
    }
    prices[currency] = value;
  }
  if (Object.keys(prices).length === 0) throw new ValidationError("A product needs a price in at least one currency", "prices");
  return prices;
}

const FIELDS = ["name", "description", "unit_label", "prices", "tax_rate"];

export function parseNewProduct(body: unknown): NewProduct {
  const input = asInput(body);
  rejectUnknown(input, FIELDS);
  return {
    name: requireString(input, "name", 200),
    description: optionalString(input, "description", 1000) ?? null,
    unit_label: optionalString(input, "unit_label", 20) ?? null,
    prices: readPrices(input),
    tax_rate_id: optionalString(input, "tax_rate", 40) ?? null,
  };
}

export function parseProductChanges(body: unknown): ProductChanges {
  const input = asInput(body);
  rejectUnknown(input, [...FIELDS, "active"]);
  const changes: ProductChanges = {};
  if (has(input, "name")) changes.name = requireString(input, "name", 200);
  const description = optionalString(input, "description", 1000);
  if (description !== undefined) changes.description = description;
  const unit = optionalString(input, "unit_label", 20);
  if (unit !== undefined) changes.unit_label = unit;
  if (has(input, "prices")) changes.prices = readPrices(input);
  const taxRate = optionalString(input, "tax_rate", 40);
  if (taxRate !== undefined) changes.tax_rate_id = taxRate;
  const active = optionalBoolean(input, "active");
  if (active !== undefined) changes.active = active;
  return changes;
}

export class ProductService {
  readonly #deps: Deps;

  constructor(deps: Deps) {
    this.#deps = deps;
  }

  #checkTaxRate(id: string | null): void {
    if (id !== null && !this.#deps.store.taxRates.get(id)) throw new ValidationError(`No such tax rate: ${id}`, "tax_rate");
  }

  create(input: NewProduct): Product {
    this.#checkTaxRate(input.tax_rate_id);
    const product: Product = {
      id: this.#deps.ids.next("prod"),
      ...input,
      active: true,
      created_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.#deps.store.products.insert(product);
    return product;
  }

  find(id: string): Product | undefined {
    return this.#deps.store.products.get(id);
  }

  get(id: string): Product {
    const product = this.find(id);
    if (!product) throw new NotFoundError("product", id);
    return product;
  }

  update(id: string, changes: ProductChanges): Product {
    if (changes.tax_rate_id !== undefined) this.#checkTaxRate(changes.tax_rate_id);
    const product = { ...this.get(id), ...changes };
    this.#deps.store.products.update(product);
    return product;
  }

  list(includeInactive: boolean, page: PageRequest): PageResult<Product> {
    const products = this.#deps.store.products
      .all()
      .filter((product) => includeInactive || product.active)
      .sort(newestFirst);
    return paginate(products, page);
  }
}
