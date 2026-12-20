import { addDays } from "../util/dates.ts";
import { allocate } from "../money/money.ts";
import type { Money } from "../money/money.ts";

export interface Instalment {
  number: number;
  due_on: string;
  amount: Money;
}

/**
 * Splits what is due into `count` instalments, `intervalDays` apart, the first on `firstDueOn`. The parts
 * add up to the amount exactly; earlier instalments take the odd minor units.
 */
export function planInstalments(due: Money, count: number, firstDueOn: string, intervalDays: number): Instalment[] {
  if (!Number.isInteger(count) || count < 1 || count > 24) throw new RangeError("count must be from 1 to 24");
  return allocate(due, Array.from({ length: count }, () => 1)).map((amount, index) => ({
    number: index + 1,
    due_on: addDays(firstDueOn, index * intervalDays),
    amount,
  }));
}
