import type { TaxRoundingMode } from "../invoices/invoice-tax.ts";

export interface Address {
  line1: string;
  line2: string | null;
  city: string;
  postal_code: string;
  country: string;
}

export interface Customer {
  id: string;
  name: string;
  email: string;
  /** Every invoice of the customer is in this currency. */
  currency: string;
  /** How amounts and dates are shown to the customer, a BCP 47 tag such as "en-US" or "de-DE". */
  locale: string;
  /** Days from issue to due date. */
  payment_terms_days: number;
  tax_exempt: boolean;
  /** Set on every customer; the migrations give older ones `line`. */
  tax_rounding: TaxRoundingMode;
  tax_id: string | null;
  address: Address | null;
  created_at: string;
  archived_at: string | null;
}
