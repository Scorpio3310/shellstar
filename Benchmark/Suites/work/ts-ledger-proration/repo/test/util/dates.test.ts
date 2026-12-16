import { test } from "node:test";
import assert from "node:assert/strict";
import { addDays, addMonths, daysBetween, inRange, isIsoDate, longDate, parseIsoDate, toIsoDate } from "../../src/util/dates.ts";

test("tells real dates from look-alikes", () => {
  assert.ok(isIsoDate("2026-02-28"));
  assert.ok(isIsoDate("2028-02-29"));
  assert.equal(isIsoDate("2026-02-29"), false);
  assert.equal(isIsoDate("2026-13-01"), false);
  assert.equal(isIsoDate("2026-1-01"), false);
  assert.equal(isIsoDate("2026-01-01T00:00:00Z"), false);
});

test("parses and prints dates in UTC", () => {
  assert.equal(parseIsoDate("2026-03-31").toISOString(), "2026-03-31T00:00:00.000Z");
  assert.equal(toIsoDate(new Date("2026-03-31T23:59:59.999Z")), "2026-03-31");
  assert.throws(() => parseIsoDate("31/03/2026"), RangeError);
});

test("adds days across months and years", () => {
  assert.equal(addDays("2026-01-31", 1), "2026-02-01");
  assert.equal(addDays("2026-12-15", 30), "2027-01-14");
  assert.equal(addDays("2026-03-01", -1), "2026-02-28");
});

test("counts days between dates", () => {
  assert.equal(daysBetween("2026-01-01", "2026-01-31"), 30);
  assert.equal(daysBetween("2026-01-31", "2026-01-01"), -30);
  assert.equal(daysBetween("2026-03-28", "2026-04-02"), 5);
});

test("adds months, keeping to the anchor day where the month allows", () => {
  assert.equal(addMonths("2026-01-15", 1), "2026-02-15");
  assert.equal(addMonths("2026-01-31", 1), "2026-02-28");
  assert.equal(addMonths("2026-02-28", 1, 31), "2026-03-31");
  assert.equal(addMonths("2026-11-30", 3), "2027-02-28");
  assert.equal(addMonths("2027-12-31", 12), "2028-12-31");
});

test("checks ranges with open ends", () => {
  assert.ok(inRange("2026-05-01", "2026-05-01", "2026-05-31"));
  assert.ok(inRange("2026-05-31", "2026-05-01", "2026-05-31"));
  assert.equal(inRange("2026-06-01", "2026-05-01", "2026-05-31"), false);
  assert.ok(inRange("1999-01-01", null, "2026-05-31"));
  assert.ok(inRange("2099-01-01", "2026-05-01", null));
});

test("spells dates out for people", () => {
  assert.equal(longDate("2027-01-31"), "31 Jan 2027");
  assert.equal(longDate("2026-09-05"), "5 Sep 2026");
});
