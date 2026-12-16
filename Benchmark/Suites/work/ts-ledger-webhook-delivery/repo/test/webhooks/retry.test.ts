import { test } from "node:test";
import assert from "node:assert/strict";
import { MAX_ATTEMPTS, describeSchedule, nextAttemptAfter, retryAfterMs } from "../../src/webhooks/retry.ts";

const failedAt = new Date("2026-03-02T09:00:00.000Z");

test("waits longer after each failure", () => {
  const waits = [];
  for (let attempts = 1; attempts < MAX_ATTEMPTS; attempts += 1) {
    waits.push((nextAttemptAfter(attempts, failedAt)!.getTime() - failedAt.getTime()) / 60_000);
  }
  assert.deepEqual(waits, [1, 5, 30, 120, 360, 720, 1440]);
});

test("gives up after the last retry", () => {
  assert.equal(MAX_ATTEMPTS, 8);
  assert.equal(nextAttemptAfter(MAX_ATTEMPTS, failedAt), null);
  assert.throws(() => nextAttemptAfter(0, failedAt), RangeError);
});

test("describes itself", () => {
  assert.equal(describeSchedule(), "retried after 1m, 5m, 30m, 2h, 6h, 12h, 24h");
});

test("reads Retry-After as seconds or as an HTTP date", () => {
  assert.equal(retryAfterMs("120", failedAt), 120_000);
  assert.equal(retryAfterMs(" 0 ", failedAt), 0);
  assert.equal(retryAfterMs("Mon, 02 Mar 2026 10:30:00 GMT", failedAt), 90 * 60_000);
  assert.equal(retryAfterMs("Mon, 02 Mar 2026 08:00:00 GMT", failedAt), 0, "a date in the past asks for no wait");
  assert.equal(retryAfterMs(undefined, failedAt), null);
  assert.equal(retryAfterMs("soon", failedAt), null);
  assert.equal(retryAfterMs("-5", failedAt), null);
  assert.equal(retryAfterMs("1.5", failedAt), null);
});
