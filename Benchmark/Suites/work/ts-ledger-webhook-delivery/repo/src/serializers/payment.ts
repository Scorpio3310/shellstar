import { money, toDecimalString } from "../money/money.ts";
import type { Payment } from "../payments/payment.ts";

export function serializePayment(payment: Payment): Record<string, unknown> {
  return {
    id: payment.id,
    object: "payment",
    invoice: payment.invoice_id,
    amount: toDecimalString(money(payment.amount_minor, payment.currency)),
    currency: payment.currency,
    method: payment.method,
    reference: payment.reference,
    received_on: payment.received_on,
    created_at: payment.created_at,
  };
}
