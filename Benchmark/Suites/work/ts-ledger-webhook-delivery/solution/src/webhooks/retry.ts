import type { SendResult } from "./dispatcher.ts";

/**
 * How long to wait before each retry of a delivery, in minutes. A delivery is tried once and then retried
 * once for each entry, so for a little over two days in all; after the last retry it has failed.
 */
export const RETRY_MINUTES: readonly number[] = [1, 5, 30, 120, 360, 720, 1440];

export const MAX_ATTEMPTS = RETRY_MINUTES.length + 1;

/** The longest an endpoint can make a delivery wait with `Retry-After`. */
export const MAX_RETRY_AFTER_MS = 24 * 60 * 60_000;

/** When to try again after `attempts` failed tries, or null when there are no tries left. */
export function nextAttemptAfter(attempts: number, failedAt: Date): Date | null {
  if (attempts < 1) throw new RangeError("A delivery is retried only after it has been tried");
  const minutes = RETRY_MINUTES[attempts - 1];
  if (minutes === undefined) return null;
  return new Date(failedAt.getTime() + minutes * 60_000);
}

/**
 * How long a `Retry-After` value asks to wait from `now`, in milliseconds: delay-seconds ("120") or an
 * HTTP date ("Wed, 21 Oct 2026 07:28:00 GMT"). Null when there is no value or it can't be read; a date
 * in the past asks for no wait.
 */
export function retryAfterMs(value: string | undefined, now: Date): number | null {
  if (value === undefined) return null;
  const text = value.trim();
  if (/^\d+$/.test(text)) return Number(text) * 1000;
  if (!/^[A-Za-z]{3}, \d{2} [A-Za-z]{3} \d{4} \d{2}:\d{2}:\d{2} GMT$/.test(text)) return null;
  const at = Date.parse(text);
  if (Number.isNaN(at)) return null;
  return Math.max(0, at - now.getTime());
}

/** Answers that may say when to try again. */
const MAY_ASK_TO_WAIT = new Set([429, 503]);

/**
 * When to try a delivery again after its `attempts`-th try failed with `answer` (null when there was no
 * answer at all), or null when it has had every try the schedule allows. A 429 or 503 may ask for a longer
 * wait with `Retry-After`; the delivery then waits as long as asked, up to a day, but never less than the
 * schedule says.
 */
export function retryAt(attempts: number, failedAt: Date, answer: SendResult | null): Date | null {
  const scheduled = nextAttemptAfter(attempts, failedAt);
  if (scheduled === null) return null;
  if (answer === null || !MAY_ASK_TO_WAIT.has(answer.status)) return scheduled;
  const asked = retryAfterMs(header(answer.headers, "retry-after"), failedAt);
  if (asked === null) return scheduled;
  const wait = Math.min(asked, MAX_RETRY_AFTER_MS);
  return new Date(Math.max(scheduled.getTime(), failedAt.getTime() + wait));
}

/** A header's value, whatever the case of its name. */
function header(headers: Record<string, string>, name: string): string | undefined {
  for (const [key, value] of Object.entries(headers)) {
    if (key.toLowerCase() === name) return value;
  }
  return undefined;
}

/** A short description of the schedule, for the documentation and `ledger webhooks --help`. */
export function describeSchedule(): string {
  const parts = RETRY_MINUTES.map((minutes) => (minutes < 60 ? `${minutes}m` : `${minutes / 60}h`));
  return `retried after ${parts.join(", ")}`;
}
