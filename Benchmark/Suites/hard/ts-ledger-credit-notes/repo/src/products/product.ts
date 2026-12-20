/**
 * Something the business sells again and again, with a price in each currency it is sold in. An invoice
 * line can name a product instead of spelling out its description, price and tax rate.
 */
export interface Product {
  id: string;
  name: string;
  description: string | null;
  /** What one of it is called on an invoice: "hour", "seat", "kg". */
  unit_label: string | null;
  /** Unit prices by currency code, as decimal strings: `{ "USD": "140.00", "EUR": "130.00" }`. */
  prices: Record<string, string>;
  tax_rate_id: string | null;
  active: boolean;
  created_at: string;
}
