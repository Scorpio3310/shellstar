import { ValidationError } from "../util/errors.ts";
import type { Deps } from "../deps.ts";
import type { Product } from "../products/product.ts";
import type { LineItem } from "./invoice.ts";
import type { NewLine } from "./validation.ts";

/** What `checkLines` gives for a line: everything an invoice line holds but its id. */
export type PricedLine = Omit<LineItem, "id" | "product_id"> & { product_id: string | null };

function productFor(deps: Deps, id: string, currency: string, at: string): Product {
  const product = deps.store.products.get(id);
  if (product === undefined) throw new ValidationError(`No such product: ${id}`, `${at}.product`);
  if (!product.active) throw new ValidationError(`Product ${id} is no longer sold`, `${at}.product`);
  return product;
}

function checkRate(deps: Deps, id: string, at: string): void {
  const rate = deps.store.taxRates.get(id);
  if (rate === undefined) throw new ValidationError(`No such tax rate: ${id}`, `${at}.tax_rate`);
  if (!rate.active) throw new ValidationError(`Tax rate ${rate.id} is no longer in use`, `${at}.tax_rate`);
}

/**
 * Checks lines and fills in what their products give, in `currency`, the first named `lines[offset]`. Pure
 * apart from reading the store: no record is written and no id is drawn.
 */
export function checkLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): PricedLine[] {
  const checked: PricedLine[] = [];
  for (let i = 0; i < lines.length; i++) {
    const at = `lines[${offset + i}]`;
    const given = lines[i];
    const productId = given.product_id ?? null;
    let description = given.description;
    let unitPrice = given.unit_price;
    let taxRateId = given.tax_rate_id;
    if (productId !== null) {
      const product = productFor(deps, productId, currency, at);
      const listed = product.prices[currency];
      if (unitPrice === null && listed === undefined) throw new ValidationError(`Product ${productId} has no price in ${currency}`, `${at}.product`);
      if (description === null) description = product.name;
      if (unitPrice === null) unitPrice = listed;
      if (taxRateId === null) taxRateId = product.tax_rate_id;
    }
    if (description === null || unitPrice === null) throw new ValidationError("A line needs a description and a unit price, or a product", at);
    if (taxRateId !== null) checkRate(deps, taxRateId, at);
    checked.push({ description, quantity: given.quantity, unit_price: unitPrice, tax_rate_id: taxRateId, product_id: productId });
  }
  return checked;
}

/** Checked lines with an id each, drawn in order once every line has passed. */
export function priceLines(deps: Deps, lines: readonly NewLine[], currency: string, offset = 0): LineItem[] {
  const checked = checkLines(deps, lines, currency, offset);
  return checked.map((line) => Object.assign({ id: deps.ids.next("li") }, line));
}
