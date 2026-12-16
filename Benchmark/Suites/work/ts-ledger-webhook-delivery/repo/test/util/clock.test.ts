import { test } from "node:test";
import assert from "node:assert/strict";
import { fixedClock, manualClock, systemClock } from "../../src/util/clock.ts";

test("a manual clock stands still until moved", () => {
  const clock = manualClock("2026-03-02T09:00:00.000Z");
  assert.equal(clock.now().toISOString(), "2026-03-02T09:00:00.000Z");
  assert.equal(clock.now().toISOString(), "2026-03-02T09:00:00.000Z");
  clock.advance(90_000);
  assert.equal(clock.now().toISOString(), "2026-03-02T09:01:30.000Z");
  clock.set("2027-01-01T00:00:00.000Z");
  assert.equal(clock.now().toISOString(), "2027-01-01T00:00:00.000Z");
});

test("a clock's dates cannot be changed from outside", () => {
  const clock = fixedClock("2026-03-02T09:00:00.000Z");
  clock.now().setUTCFullYear(1999);
  assert.equal(clock.now().getUTCFullYear(), 2026);
});

test("refuses instants it cannot read", () => {
  assert.throws(() => manualClock("next tuesday"), RangeError);
});

test("the system clock tells the time", () => {
  assert.ok(Math.abs(systemClock.now().getTime() - Date.now()) < 1000);
});
