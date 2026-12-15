import type { TaxRate } from "../tax/tax-rate.ts";

export function serializeTaxRate(rate: TaxRate): Record<string, unknown> {
  return {
    id: rate.id,
    object: "tax_rate",
    name: rate.name,
    percent: rate.percent,
    country: rate.country,
    active: rate.active,
    created_at: rate.created_at,
  };
}
