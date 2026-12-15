import { ValidationError } from "../util/errors.ts";
import { parseDecimal } from "../money/decimal.ts";
import {
  asInput,
  has,
  nested,
  optionalString,
  rejectUnknown,
  requireArray,
  requireDecimal,
  requireString,
} from "../validation/fields.ts";
import type { Input } from "../validation/fields.ts";

/**
 * A line as a request gives it. A line that names a product may leave out its description, unit price
 * and tax rate: the product's are used, the price in the invoice's currency.
 */
export interface NewLine {
  description: string | null;
  quantity: string;
  unit_price: string | null;
  tax_rate_id: string | null;
  product_id?: string | null;
}

export interface NewInvoice {
  customer_id: string;
  lines: NewLine[];
  memo: string | null;
  po_number: string | null;
}

export interface InvoiceChanges {
  memo?: string | null;
  po_number?: string | null;
  lines?: NewLine[];
}

const MAX_DECIMALS = 6;

function readTaxRate(input: Input): string | null {
  if (!has(input, "tax_rate") || input.tax_rate === null) return null;
  return requireString(input, "tax_rate", 40);
}

export function parseLine(raw: unknown): NewLine {
  const input = asInput(raw, "line");
  rejectUnknown(input, ["description", "quantity", "unit_price", "tax_rate", "product"]);
  const product = has(input, "product") && input.product !== null ? requireString(input, "product", 40) : null;
  const quantity = requireDecimal(input, "quantity", { positive: true });
  if (parseDecimal(quantity).scale > MAX_DECIMALS) throw new ValidationError(`quantity may have at most ${MAX_DECIMALS} decimals`, "quantity");
  let unitPrice: string | null = null;
  if (product === null || has(input, "unit_price")) {
    unitPrice = requireDecimal(input, "unit_price", { nonNegative: true });
    if (parseDecimal(unitPrice).scale > MAX_DECIMALS) throw new ValidationError(`unit_price may have at most ${MAX_DECIMALS} decimals`, "unit_price");
  }
  const description = product === null || has(input, "description") ? requireString(input, "description", 300) : null;
  return { description, quantity, unit_price: unitPrice, tax_rate_id: readTaxRate(input), product_id: product };
}

function parseLines(input: Input): NewLine[] {
  return requireArray(input, "lines", 200).map((raw, index) => nested(`lines[${index}]`, () => parseLine(raw)));
}

export function parseNewInvoice(body: unknown): NewInvoice {
  const input = asInput(body);
  rejectUnknown(input, ["customer", "lines", "memo", "po_number"]);
  return {
    customer_id: requireString(input, "customer", 40),
    lines: has(input, "lines") ? parseLines(input) : [],
    memo: optionalString(input, "memo", 2000) ?? null,
    po_number: optionalString(input, "po_number", 60) ?? null,
  };
}

export function parseInvoiceChanges(body: unknown): InvoiceChanges {
  const input = asInput(body);
  if (has(input, "customer")) throw new ValidationError("An invoice's customer cannot change", "customer");
  rejectUnknown(input, ["lines", "memo", "po_number"]);
  const changes: InvoiceChanges = {};
  const memo = optionalString(input, "memo", 2000);
  if (memo !== undefined) changes.memo = memo;
  const po = optionalString(input, "po_number", 60);
  if (po !== undefined) changes.po_number = po;
  if (has(input, "lines")) changes.lines = parseLines(input);
  return changes;
}
