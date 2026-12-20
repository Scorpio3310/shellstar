import { money } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { parseDecimal } from "../money/decimal.ts";
import type { TaxRate } from "../tax/tax-rate.ts";

/** `line`: each line's tax rounded on its own; `invoice`: each rate's tax rounded once for the invoice. */
export type TaxRoundingMode = "line" | "invoice";

export const TAX_ROUNDING_MODES = ["line", "invoice"] as const;

export function isTaxRoundingMode(value: unknown): value is TaxRoundingMode {
  return value === "line" || value === "invoice";
}

/** n / d rounded to a whole number, ties to the even one. d > 0, n >= 0. */
function roundTiesToEven(n: bigint, d: bigint): bigint {
  const q = n / d;
  const r = n - q * d;
  if (2n * r > d) return q + 1n;
  if (2n * r < d) return q;
  return q % 2n === 0n ? q : q + 1n;
}

/**
 * The taxes of an invoice taxed per invoice, line by line (docs/rounding.md, "Tax per invoice"): per rate,
 * the rate times the rate's net, rounded once with ties to even, then shared out over the rate's lines by
 * largest remainder. `rates[i]` is line i's rate, or null for a line without tax.
 */
export function taxesPerInvoice(nets: readonly Money[], rates: readonly (TaxRate | null)[], currency: string): Money[] {
  const result: bigint[] = nets.map(() => 0n);
  const seen = new Set<string>();
  for (let first = 0; first < rates.length; first++) {
    const rate = rates[first];
    if (rate === null || seen.has(rate.id)) continue;
    seen.add(rate.id);
    const members: number[] = [];
    rates.forEach((other, index) => {
      if (other !== null && other.id === rate.id) members.push(index);
    });
    const percent = parseDecimal(rate.percent);
    // tax = net × percent.units / (100 × 10^scale), in minor units
    const denominator = 100n * 10n ** BigInt(percent.scale);
    let net = 0n;
    for (const index of members) net += BigInt(nets[index].minor);
    if (net === 0n) continue;
    const tax = roundTiesToEven(net * percent.units, denominator);
    // Shares in proportion to the nets: floor first, then the largest remainders, earlier first on ties.
    const shares = members.map((index) => {
      const weight = BigInt(nets[index].minor);
      return { index, floor: (tax * weight) / net, rest: (tax * weight) % net };
    });
    let left = tax - shares.reduce((total, share) => total + share.floor, 0n);
    const order = [...shares].sort((a, b) => (a.rest === b.rest ? a.index - b.index : a.rest > b.rest ? -1 : 1));
    for (const share of order) {
      if (left <= 0n) break;
      if (nets[share.index].minor === 0) continue;
      share.floor += 1n;
      left -= 1n;
    }
    for (const share of shares) result[share.index] = share.floor;
  }
  return result.map((units) => money(Number(units), currency));
}
