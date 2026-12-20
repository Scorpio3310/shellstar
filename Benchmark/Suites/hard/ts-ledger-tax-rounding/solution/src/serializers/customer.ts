import type { Customer } from "../customers/customer.ts";

export function serializeCustomer(customer: Customer): Record<string, unknown> {
  return {
    id: customer.id,
    object: "customer",
    name: customer.name,
    email: customer.email,
    currency: customer.currency,
    locale: customer.locale,
    payment_terms_days: customer.payment_terms_days,
    tax_exempt: customer.tax_exempt,
    tax_rounding: customer.tax_rounding ?? "line",
    tax_id: customer.tax_id,
    address: customer.address,
    created_at: customer.created_at,
    archived_at: customer.archived_at,
  };
}
