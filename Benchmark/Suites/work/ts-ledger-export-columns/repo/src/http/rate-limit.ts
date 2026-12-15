import { createHash } from "node:crypto";
import type { Clock } from "../util/clock.ts";

export interface RateDecision {
  allowed: boolean;
  /** Requests left in the current window. */
  remaining: number;
  /** Whole seconds until a request will be allowed again; 0 when allowed now. */
  retryAfter: number;
}

/**
 * A token bucket per API key: each key may send `perMinute` requests in a burst, and earns them back at
 * an even rate over a minute. Buckets live in memory, so a restart forgets them; with one process per
 * deployment that is what we want. A limit of 0 turns limiting off.
 */
export class RateLimiter {
  readonly #perMinute: number;
  readonly #clock: Clock;
  readonly #buckets = new Map<string, { tokens: number; at: number }>();

  constructor(perMinute: number, clock: Clock) {
    if (!Number.isInteger(perMinute) || perMinute < 0) throw new RangeError("perMinute must be a whole number, 0 or more");
    this.#perMinute = perMinute;
    this.#clock = clock;
  }

  get enabled(): boolean {
    return this.#perMinute > 0;
  }

  take(client: string): RateDecision {
    if (!this.enabled) return { allowed: true, remaining: Number.POSITIVE_INFINITY, retryAfter: 0 };
    const now = this.#clock.now().getTime();
    const id = createHash("sha256").update(client).digest("hex");
    const bucket = this.#buckets.get(id) ?? { tokens: this.#perMinute, at: now };
    const earned = ((now - bucket.at) / 60_000) * this.#perMinute;
    bucket.tokens = Math.min(this.#perMinute, bucket.tokens + Math.max(0, earned));
    bucket.at = now;
    this.#buckets.set(id, bucket);
    if (bucket.tokens >= 1) {
      bucket.tokens -= 1;
      return { allowed: true, remaining: Math.floor(bucket.tokens), retryAfter: 0 };
    }
    const wait = ((1 - bucket.tokens) / this.#perMinute) * 60;
    return { allowed: false, remaining: 0, retryAfter: Math.max(1, Math.ceil(wait)) };
  }
}
