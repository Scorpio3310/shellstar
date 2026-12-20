import { multiply as multiplyDecimal, parseDecimal } from "../money/decimal.ts";
import { fromDecimal, subtract, sum, zero, money } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { taxFor } from "../tax/tax.ts";
import { taxesPerInvoice } from "./invoice-tax.ts";
import type { TaxRoundingMode } from "./invoice-tax.ts";
import type { TaxRate } from "../tax/tax-rate.ts";
import type { Payment } from "../payments/payment.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import type { Invoice, LineItem } from "./invoice.ts";

export interface LineTotals {
  line_id: string;
  net: Money;
  tax: Money;
  total: Money;
  rate: TaxRate | null;
}

export interface TaxSummary {
  rate: TaxRate;
  net: Money;
  tax: Money;
}

export interface InvoiceTotals {
  currency: string;
  /** Whether the tax was rounded per line or per invoice. */
  rounding: TaxRoundingMode;
  lines: LineTotals[];
  subtotal: Money;
  tax: Money;
  total: Money;
  credited: Money;
  paid: Money;
  /** What the customer still owes. Nothing for a void invoice. */
  due: Money;
  /** Net and tax per rate, in the order the rates first appear on the invoice. */
  taxSummary: TaxSummary[];
}

export interface TotalsInput {
  invoice: Invoice;
  taxRates: ReadonlyMap<string, TaxRate>;
  taxExempt: boolean;
  /** Per line unless said otherwise. */
  rounding?: TaxRoundingMode;
  payments: readonly Payment[];
  creditNotes: readonly CreditNote[];
}

/** One line's net amount: quantity times unit price, rounded half-up to the currency's minor unit. */
export function lineNet(line: LineItem, currency: string): Money {
  return fromDecimal(multiplyDecimal(parseDecimal(line.quantity), parseDecimal(line.unit_price)), currency);
}

/**
 * The invoice's amounts. Each line is rounded on its own, net and tax alike, and the rounded lines are
 * summed: the invoice shows the same numbers as its lines add up to, as accountants expect.
 */
export function computeTotals(input: TotalsInput): InvoiceTotals {
  const { invoice, taxRates, taxExempt } = input;
  const currency = invoice.currency;
  const rounding = input.rounding ?? "line";
  const rates = invoice.lines.map((line) => (!taxExempt && line.tax_rate_id !== null ? (taxRates.get(line.tax_rate_id) ?? null) : null));
  const nets = invoice.lines.map((line) => lineNet(line, currency));
  const shared = rounding === "invoice" ? taxesPerInvoice(nets, rates, currency) : null;
  const lines = invoice.lines.map((line, index): LineTotals => {
    const rate = rates[index];
    const net = nets[index];
    const tax = shared !== null ? shared[index] : taxFor(net, rate);
    return { line_id: line.id, net, tax, total: sum([net, tax], currency), rate };
  });
  const subtotal = sum(lines.map((line) => line.net), currency);
  const tax = sum(lines.map((line) => line.tax), currency);
  const total = sum([subtotal, tax], currency);
  const credited = sum(input.creditNotes.map((note) => money(note.amount_minor, currency)), currency);
  const paid = sum(input.payments.map((payment) => money(payment.amount_minor, currency)), currency);
  const due = invoice.status === "void" ? zero(currency) : subtract(subtract(total, credited), paid);
  return { currency, rounding, lines, subtotal, tax, total, credited, paid, due, taxSummary: summarizeTax(lines, currency) };
}

function summarizeTax(lines: readonly LineTotals[], currency: string): TaxSummary[] {
  const byRate = new Map<string, TaxSummary>();
  for (const line of lines) {
    if (line.rate === null) continue;
    const entry = byRate.get(line.rate.id) ?? { rate: line.rate, net: zero(currency), tax: zero(currency) };
    byRate.set(line.rate.id, {
      rate: line.rate,
      net: sum([entry.net, line.net], currency),
      tax: sum([entry.tax, line.tax], currency),
    });
  }
  return [...byRate.values()];
}
