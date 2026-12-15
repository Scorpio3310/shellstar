export interface TaxRate {
  id: string;
  /** As printed on invoices: "VAT 20%", "Sales tax (NY)". */
  name: string;
  /** A decimal string: "20", "7.5", "8.875". */
  percent: string;
  country: string | null;
  active: boolean;
  created_at: string;
}
