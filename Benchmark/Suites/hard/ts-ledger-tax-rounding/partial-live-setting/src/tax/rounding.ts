import { multiply, roundHalfEven } from "../money/decimal.ts";
import { allocate, money, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { taxFactor, taxFor } from "./tax.ts";
import type { TaxRate } from "./tax-rate.ts";

/**
 * How an invoice's tax is rounded (docs/rounding.md): `line`, each line on its own, half up; or `invoice`,
 * once per rate on the invoice, half to even, and shared out over the rate's lines.
 */
export type TaxRounding = "line" | "invoice";

export const TAX_ROUNDINGS: readonly TaxRounding[] = ["line", "invoice"];

/** A line as tax sees it: its rounded net and its rate, or null when it is not taxed. */
export interface TaxedLine {
  net: Money;
  rate: TaxRate | null;
}

/** The tax of each line, in the lines' order, rounded as `rounding` says. */
export function lineTaxes(lines: readonly TaxedLine[], currency: string, rounding: TaxRounding): Money[] {
  if (rounding === "line") return lines.map((line) => (line.rate === null ? zero(currency) : taxFor(line.net, line.rate)));
  const taxes = lines.map(() => zero(currency));
  const byRate = new Map<string, number[]>();
  lines.forEach((line, index) => {
    if (line.rate === null) return;
    const indexes = byRate.get(line.rate.id) ?? [];
    indexes.push(index);
    byRate.set(line.rate.id, indexes);
  });
  for (const indexes of byRate.values()) {
    const rate = lines[indexes[0]].rate!;
    const nets = indexes.map((index) => lines[index].net.minor);
    const net = nets.reduce((a, b) => a + b, 0);
    if (net === 0) continue;
    const exact = multiply({ units: BigInt(net), scale: 0 }, taxFactor(rate));
    const tax = money(Number(roundHalfEven(exact, 0)), currency);
    allocate(tax, nets).forEach((share, position) => {
      taxes[indexes[position]] = share;
    });
  }
  return taxes;
}
