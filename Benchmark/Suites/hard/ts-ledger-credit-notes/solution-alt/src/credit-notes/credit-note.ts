export interface CreditNote {
  id: string;
  number: string;
  invoice_id: string;
  /** In the invoice currency's minor unit; always positive. */
  amount_minor: number;
  currency: string;
  reason: string;
  /** `void` once voided (issued by mistake); notes saved before voiding existed have no status and are issued. */
  status?: "issued" | "void";
  created_at: string;
  voided_at?: string | null;
}
