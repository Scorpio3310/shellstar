import type { Product } from "../products/product.ts";

export function serializeProduct(product: Product): Record<string, unknown> {
  return {
    id: product.id,
    object: "product",
    name: product.name,
    description: product.description,
    unit_label: product.unit_label,
    prices: product.prices,
    tax_rate: product.tax_rate_id,
    active: product.active,
    created_at: product.created_at,
  };
}
