export type PaymentMethod = "bank_transfer" | "card" | "cash" | "cheque" | "other";

export const PAYMENT_METHODS: readonly PaymentMethod[] = ["bank_transfer", "card", "cash", "cheque", "other"];

export interface Payment {
  id: string;
  invoice_id: string;
  /** In the invoice currency's minor unit. */
  amount_minor: number;
  currency: string;
  method: PaymentMethod;
  reference: string | null;
  received_on: string;
  created_at: string;
}

export function isPaymentMethod(text: string): text is PaymentMethod {
  return (PAYMENT_METHODS as readonly string[]).includes(text);
}
