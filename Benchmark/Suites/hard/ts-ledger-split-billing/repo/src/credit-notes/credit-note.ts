export interface CreditNote {
  id: string;
  number: string;
  invoice_id: string;
  /** In the invoice currency's minor unit; always positive. */
  amount_minor: number;
  currency: string;
  reason: string;
  created_at: string;
}
