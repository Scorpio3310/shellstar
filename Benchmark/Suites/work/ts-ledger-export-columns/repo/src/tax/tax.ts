import { parseDecimal, shift } from "../money/decimal.ts";
import type { Decimal } from "../money/decimal.ts";
import { multiply, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import type { TaxRate } from "./tax-rate.ts";

/** The rate as a factor: 20% is 0.20, 8.875% is 0.08875. */
export function taxFactor(rate: TaxRate): Decimal {
  return shift(parseDecimal(rate.percent), 2);
}

/** The tax on one line's net amount, rounded half-up to the minor unit. Tax is worked out per line, never on the total. */
export function taxFor(net: Money, rate: TaxRate | null): Money {
  if (rate === null) return zero(net.currency);
  return multiply(net, taxFactor(rate));
}

/** "VAT 20%" when the name does not say the rate already. */
export function describeRate(rate: TaxRate): string {
  return rate.name.includes("%") ? rate.name : `${rate.name} ${rate.percent}%`;
}
