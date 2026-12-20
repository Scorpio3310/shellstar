/**
 * How long to wait before each retry of a delivery, in minutes. A delivery is tried once and then retried
 * once for each entry, so for a little over two days in all; after the last retry it has failed.
 */
export const RETRY_MINUTES: readonly number[] = [1, 5, 30, 120, 360, 720, 1440];

export const MAX_ATTEMPTS = RETRY_MINUTES.length + 1;

/** When to try again after `attempts` failed tries, or null when there are no tries left. */
export function nextAttemptAfter(attempts: number, failedAt: Date): Date | null {
  if (attempts < 1) throw new RangeError("A delivery is retried only after it has been tried");
  const minutes = RETRY_MINUTES[attempts - 1];
  if (minutes === undefined) return null;
  return new Date(failedAt.getTime() + minutes * 60_000);
}

/** A short description of the schedule, for the documentation and `ledger webhooks --help`. */
export function describeSchedule(): string {
  const parts = RETRY_MINUTES.map((minutes) => (minutes < 60 ? `${minutes}m` : `${minutes / 60}h`));
  return `retried after ${parts.join(", ")}`;
}
