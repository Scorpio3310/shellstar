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

/** Lines as an invoice stores them: products looked up, tax rates checked, each given an id. */
export function priceLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): LineItem[] {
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
    return {
      id: deps.ids.next("li"),
      description,
      quantity: line.quantity,
      unit_price: unitPrice,
      tax_rate_id: taxRateId,
      product_id: productId,
    };
  });
}

/** The lines checked and priced as an invoice's are, without their ids: for checking lines before making anything. */
export function checkLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): PricedLine[] {
  return priceLines(deps, lines, currency, offset).map(({ id: _id, ...line }) => ({ ...line, product_id: line.product_id ?? null }));
}
