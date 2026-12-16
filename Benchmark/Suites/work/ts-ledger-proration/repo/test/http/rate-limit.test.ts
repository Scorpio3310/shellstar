import { test } from "node:test";
import assert from "node:assert/strict";
import { RateLimiter } from "../../src/http/rate-limit.ts";
import { manualClock } from "../../src/util/clock.ts";
import { get, makeApp } from "../helpers.ts";

test("allows a burst, then one request per share of the minute", () => {
  const clock = manualClock("2026-03-02T09:00:00.000Z");
  const limiter = new RateLimiter(3, clock);
  assert.deepEqual([1, 2, 3].map(() => limiter.take("key").allowed), [true, true, true]);
  assert.deepEqual(limiter.take("key"), { allowed: false, remaining: 0, retryAfter: 20 });
  clock.advance(20_000);
  assert.equal(limiter.take("key").allowed, true);
  assert.equal(limiter.take("key").allowed, false);
});

test("counts each key on its own", () => {
  const limiter = new RateLimiter(1, manualClock("2026-03-02T09:00:00.000Z"));
  assert.equal(limiter.take("a").allowed, true);
  assert.equal(limiter.take("b").allowed, true);
  assert.equal(limiter.take("a").allowed, false);
});

test("never saves up more than one burst", () => {
  const clock = manualClock("2026-03-02T09:00:00.000Z");
  const limiter = new RateLimiter(2, clock);
  clock.advance(3_600_000);
  assert.deepEqual([1, 2, 3].map(() => limiter.take("key").allowed), [true, true, false]);
});

test("a limit of 0 is no limit", () => {
  const limiter = new RateLimiter(0, manualClock("2026-03-02T09:00:00.000Z"));
  for (let i = 0; i < 1000; i += 1) assert.equal(limiter.take("key").allowed, true);
});

test("the API answers 429 with Retry-After", async () => {
  const t = makeApp({ config: { rateLimitPerMinute: 2 } });
  assert.equal((await get(t, "/v1/customers")).status, 200);
  assert.equal((await get(t, "/v1/customers")).status, 200);
  const limited = await get(t, "/v1/customers");
  assert.equal(limited.status, 429);
  assert.equal(limited.body.error.code, "rate_limited");
  assert.equal(limited.headers["retry-after"], "30");
  const health = await t.app.handle({ method: "GET", url: "/health" });
  assert.equal(health.status, 200, "health is not limited");
});
