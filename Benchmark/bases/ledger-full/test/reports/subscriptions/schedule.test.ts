import { test } from "node:test";
import assert from "node:assert/strict";
import { firstRunOn, isoWeekday, nextRunAfter } from "../../../src/reports/subscriptions/subscription.ts";
import type { ScheduleRule } from "../../../src/reports/subscriptions/subscription.ts";

const daily: ScheduleRule = { frequency: "daily", weekday: null, month_day: null };
const mondays: ScheduleRule = { frequency: "weekly", weekday: 1, month_day: null };
const tuesdays: ScheduleRule = { frequency: "weekly", weekday: 2, month_day: null };
const sundays: ScheduleRule = { frequency: "weekly", weekday: 7, month_day: null };
const fifteenth: ScheduleRule = { frequency: "monthly", weekday: null, month_day: 15 };
const first: ScheduleRule = { frequency: "monthly", weekday: null, month_day: 1 };

test("weekdays count from Monday, as ISO 8601 does", () => {
  assert.equal(isoWeekday("2026-03-30"), 1);
  assert.equal(isoWeekday("2026-03-31"), 2);
  assert.equal(isoWeekday("2026-04-05"), 7);
});

test("a daily subscription starts the day it is made", () => {
  assert.equal(firstRunOn(daily, "2026-03-31"), "2026-03-31");
  assert.equal(nextRunAfter(daily, "2026-03-31"), "2026-04-01");
});

test("a weekly subscription starts on its next weekday, today included", () => {
  assert.equal(firstRunOn(mondays, "2026-03-31"), "2026-04-06");
  assert.equal(firstRunOn(tuesdays, "2026-03-31"), "2026-03-31");
  assert.equal(firstRunOn(sundays, "2026-03-31"), "2026-04-05");
  assert.equal(nextRunAfter(mondays, "2026-04-06"), "2026-04-13");
  assert.equal(nextRunAfter(tuesdays, "2026-03-31"), "2026-04-07");
});

test("a monthly subscription runs on its day, this month if it is still to come", () => {
  assert.equal(firstRunOn(fifteenth, "2026-03-10"), "2026-03-15");
  assert.equal(firstRunOn(fifteenth, "2026-03-15"), "2026-03-15");
  assert.equal(firstRunOn(fifteenth, "2026-03-31"), "2026-04-15");
  assert.equal(nextRunAfter(fifteenth, "2026-04-15"), "2026-05-15");
});

test("a monthly subscription crosses the year", () => {
  assert.equal(firstRunOn(first, "2026-12-29"), "2027-01-01");
  assert.equal(nextRunAfter(fifteenth, "2026-12-15"), "2027-01-15");
});

test("a run that was missed is not made up for twice", () => {
  // Deliveries last ran on the 6th; the next run after a late run on the 27th is the next Monday after it.
  assert.equal(nextRunAfter(mondays, "2026-04-27"), "2026-05-04");
});
