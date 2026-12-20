import { daysBetween } from "../util/dates.ts";
import { zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";

/**
 * Ageing: how long what is owed has been overdue. Accountants look at receivables in buckets of 30
 * days, and the buckets are the same in every report: not yet due ("current"), 1 to 30 days overdue, 31
 * to 60, 61 to 90, and more than 90.
 */
export type BucketId = "current" | "days_1_30" | "days_31_60" | "days_61_90" | "days_over_90";

export interface Bucket {
  readonly id: BucketId;
  readonly label: string;
  /** The fewest days overdue that fall in the bucket. */
  readonly from: number;
  /** The most, or null for no limit. */
  readonly to: number | null;
}

export const BUCKETS: readonly Bucket[] = [
  { id: "current", label: "Current", from: Number.NEGATIVE_INFINITY, to: 0 },
  { id: "days_1_30", label: "1-30 days", from: 1, to: 30 },
  { id: "days_31_60", label: "31-60 days", from: 31, to: 60 },
  { id: "days_61_90", label: "61-90 days", from: 61, to: 90 },
  { id: "days_over_90", label: "Over 90 days", from: 91, to: null },
];

/**
 * Days from the due date to `asOf`: positive when overdue, zero on the due date, negative before it. An
 * invoice without a due date is due when it is issued.
 */
export function ageInDays(dueOn: string | null, issuedOn: string, asOf: string): number {
  return daysBetween(dueOn ?? issuedOn, asOf);
}

/** Days overdue as reports show them: never below zero. */
export function daysOverdue(dueOn: string | null, issuedOn: string, asOf: string): number {
  return Math.max(0, ageInDays(dueOn, issuedOn, asOf));
}

export function bucketFor(age: number): Bucket {
  for (const bucket of BUCKETS) {
    if (age >= bucket.from && (bucket.to === null || age <= bucket.to)) return bucket;
  }
  return BUCKETS[BUCKETS.length - 1];
}

/** An amount spread over the buckets: all of it in the bucket of `age`, zero in the others. */
export function spread(amount: Money, age: number): Record<BucketId, Money> {
  const cells = {} as Record<BucketId, Money>;
  const bucket = bucketFor(age);
  for (const each of BUCKETS) cells[each.id] = each.id === bucket.id ? amount : zero(amount.currency);
  return cells;
}
