import { column } from "./column.ts";
import type { ColumnDef } from "./column.ts";

/**
 * Columns several reports share. A report that shows a customer's name calls it `customer_name` and gets
 * the same header and kind as every other report; columns only one report has live in its definition.
 */

// Invoices
export const INVOICE_NUMBER = column("invoice_number", "Invoice", "text", "The invoice's number, INV-2026-0042.");
export const STATUS = column("status", "Status", "text", "open, paid, void or uncollectible.");
export const PO_NUMBER = column("po_number", "PO number", "text", "The customer's purchase order number, if they gave one.");
export const ISSUED_ON = column("issued_on", "Issued", "date", "The date the invoice was issued.");
export const DUE_DATE = column("due_date", "Due", "date", "The date payment of the invoice is due.");
export const DAYS_OVERDUE = column("days_overdue", "Days overdue", "count", "Days past the due date on the report's date; 0 when not yet due.");

// Customers
export const CUSTOMER_ID = column("customer_id", "Customer ID", "text", "The customer's id, cus_….");
export const CUSTOMER_NAME = column("customer_name", "Customer", "text", "The customer's name.");
export const CUSTOMER_EMAIL = column("customer_email", "Email", "text", "Where the customer's invoices go.");
export const PAYMENT_TERMS_DAYS = column("payment_terms_days", "Terms (days)", "count", "Days from issue to due date.");

// Products and tax rates
export const PRODUCT_ID = column("product_id", "Product ID", "text", "The product's id; empty for lines typed in by hand.");
export const PRODUCT_NAME = column("product_name", "Product", "text", "The product's name, or (no product) for lines typed in by hand.");
export const UNIT_LABEL = column("unit_label", "Unit", "text", "What one of the product is called: hour, seat, kg.");
export const TAX_RATE_NAME = column("tax_rate_name", "Tax rate", "text", "The rate's name as printed on invoices, or (no tax).");

// Amounts
export const CURRENCY = column("currency", "Currency", "text", "The ISO 4217 code amounts on the row are in.");
export const SUBTOTAL = column("subtotal", "Subtotal", "amount", "Net amount, before tax.");
export const TAX = column("tax", "Tax", "amount", "Tax charged.");
export const TOTAL = column("total", "Total", "amount", "Subtotal plus tax.");
export const AMOUNT_PAID = column("amount_paid", "Paid", "amount", "Payments received.");
export const AMOUNT_CREDITED = column("amount_credited", "Credited", "amount", "Credit notes issued.");
export const AMOUNT_DUE = column("amount_due", "Due amount", "amount", "What is still owed.");
export const INVOICES = column("invoices", "Invoices", "count", "How many invoices the row counts.");
export const MONTH = column("month", "Month", "month", "The month the row covers, 2026-03.");

// Ageing buckets: what is owed, by how long it has been overdue on the report's date.
export const CURRENT = column("current", "Current", "amount", "Owed and not yet overdue.");
export const DAYS_1_30 = column("days_1_30", "1-30 days", "amount", "Owed, 1 to 30 days overdue.");
export const DAYS_31_60 = column("days_31_60", "31-60 days", "amount", "Owed, 31 to 60 days overdue.");
export const DAYS_61_90 = column("days_61_90", "61-90 days", "amount", "Owed, 61 to 90 days overdue.");
export const DAYS_OVER_90 = column("days_over_90", "Over 90 days", "amount", "Owed, more than 90 days overdue.");

export const COMMON_COLUMNS: readonly ColumnDef[] = [
  INVOICE_NUMBER,
  STATUS,
  PO_NUMBER,
  ISSUED_ON,
  DUE_DATE,
  DAYS_OVERDUE,
  CUSTOMER_ID,
  CUSTOMER_NAME,
  CUSTOMER_EMAIL,
  PAYMENT_TERMS_DAYS,
  PRODUCT_ID,
  PRODUCT_NAME,
  UNIT_LABEL,
  TAX_RATE_NAME,
  CURRENCY,
  SUBTOTAL,
  TAX,
  TOTAL,
  AMOUNT_PAID,
  AMOUNT_CREDITED,
  AMOUNT_DUE,
  INVOICES,
  MONTH,
  CURRENT,
  DAYS_1_30,
  DAYS_31_60,
  DAYS_61_90,
  DAYS_OVER_90,
];

/** The ageing buckets' columns, youngest first. */
export const BUCKET_COLUMNS: readonly string[] = [CURRENT.id, DAYS_1_30.id, DAYS_31_60.id, DAYS_61_90.id, DAYS_OVER_90.id];
