import { ValidationError } from "../util/errors.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import type { Deps } from "../deps.ts";
import type { LineItem } from "./invoice.ts";
import type { NewLine } from "./validation.ts";

/** A line as it will be stored, before it has an id: products looked up, the tax rate checked. */
export interface PricedLine {
  description: string;
  quantity: string;
  unit_price: string;
  tax_rate_id: string | null;
  product_id: string | null;
}

/**
 * Lines as a request gives them, checked and priced in `currency`: a product line takes the product's name,
 * price and tax rate where it leaves them out. Errors name the line by its place, counted from `offset`
 * (`lines[2].tax_rate`). Nothing is stored and no id is used, so anything may check lines before it makes
 * something of them.
 */
export function checkLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): PricedLine[] {
  const taxRates = new TaxRateRepository(deps.store);
  return lines.map((line, position) => {
    const index = offset + position;
    let { description, unit_price: unitPrice, tax_rate_id: taxRateId } = line;
    const productId = line.product_id ?? null;
    if (productId !== null) {
      const product = deps.store.products.get(productId);
      if (!product) throw new ValidationError(`No such product: ${productId}`, `lines[${index}].product`);
      if (!product.active) throw new ValidationError(`Product ${productId} is no longer sold`, `lines[${index}].product`);
      const price = product.prices[currency];
      if (unitPrice === null && price === undefined) {
        throw new ValidationError(`Product ${productId} has no price in ${currency}`, `lines[${index}].product`);
      }
      description ??= product.name;
      unitPrice ??= price ?? null;
      taxRateId ??= product.tax_rate_id;
    }
    if (description === null || unitPrice === null) throw new ValidationError("A line needs a description and a unit price, or a product", `lines[${index}]`);
    if (taxRateId !== null) {
      const rate = taxRates.find(taxRateId);
      if (!rate) throw new ValidationError(`No such tax rate: ${taxRateId}`, `lines[${index}].tax_rate`);
      if (!rate.active) throw new ValidationError(`Tax rate ${rate.id} is no longer in use`, `lines[${index}].tax_rate`);
    }
    return { description, quantity: line.quantity, unit_price: unitPrice, tax_rate_id: taxRateId, product_id: productId };
  });
}

/** Lines as an invoice stores them: checked as `checkLines` checks them, then each given an id, in order. */
export function priceLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): LineItem[] {
  return checkLines(deps, lines, currency, offset).map((line) => ({ id: deps.ids.next("li"), ...line }));
}
