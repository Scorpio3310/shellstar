import { test } from "node:test";
import assert from "node:assert/strict";
import { parseSubscription } from "../../../src/reports/subscriptions/validation.ts";
import { ValidationError } from "../../../src/util/errors.ts";

function refused(body: unknown, field: string, base?: Parameters<typeof parseSubscription>[1]): void {
  assert.throws(
    () => parseSubscription(body, base),
    (error: unknown) => error instanceof ValidationError && error.field === field,
  );
}

const weekly = { saved_report: "srp_000001", recipients: ["ap@harbour.example"], frequency: "weekly", weekday: 1 };

test("a weekly subscription, sent as CSV unless it says otherwise", () => {
  assert.deepEqual(parseSubscription(weekly), {
    saved_report_id: "srp_000001",
    recipients: ["ap@harbour.example"],
    frequency: "weekly",
    weekday: 1,
    month_day: null,
    format: "csv",
    active: true,
  });
});

test("the same address twice is kept once, whatever its case", () => {
  const parsed = parseSubscription({ ...weekly, recipients: ["ap@harbour.example", " AP@Harbour.example ", "boss@harbour.example"] });
  assert.deepEqual(parsed.recipients, ["ap@harbour.example", "boss@harbour.example"]);
});

test("needs a saved report, recipients and a frequency", () => {
  refused({ recipients: ["a@b.example"], frequency: "daily" }, "saved_report");
  refused({ saved_report: "srp_000001", frequency: "daily" }, "recipients");
  refused({ saved_report: "srp_000001", recipients: [], frequency: "daily" }, "recipients");
  refused({ saved_report: "srp_000001", recipients: ["a@b.example"] }, "frequency");
  refused({ saved_report: "srp_000001", recipients: ["a@b.example"], frequency: "hourly" }, "frequency");
});

test("refuses what is not an email address, and more than ten", () => {
  refused({ ...weekly, recipients: ["not an address"] }, "recipients");
  refused({ ...weekly, recipients: [42] }, "recipients");
  refused({ ...weekly, recipients: Array.from({ length: 11 }, (_, i) => `p${i}@example.com`) }, "recipients");
});

test("weekdays go with weekly subscriptions and month days with monthly ones", () => {
  refused({ ...weekly, weekday: undefined }, "weekday");
  refused({ ...weekly, weekday: 0 }, "weekday");
  refused({ ...weekly, weekday: 8 }, "weekday");
  refused({ ...weekly, weekday: 1.5 }, "weekday");
  refused({ ...weekly, frequency: "daily" }, "weekday");
  refused({ ...weekly, weekday: null, frequency: "monthly" }, "month_day");
  refused({ ...weekly, weekday: null, frequency: "monthly", month_day: 29 }, "month_day");
  assert.equal(parseSubscription({ ...weekly, weekday: null, frequency: "monthly", month_day: 28 }).month_day, 28);
});

test("refuses unknown fields and formats", () => {
  refused({ ...weekly, cc: ["x@y.example"] }, "cc");
  refused({ ...weekly, format: "pdf" }, "format");
  refused({ ...weekly, active: "yes" }, "active");
});

test("a change keeps what it leaves out", () => {
  const base = parseSubscription(weekly);
  assert.deepEqual(parseSubscription({ recipients: ["new@harbour.example"] }, base), { ...base, recipients: ["new@harbour.example"] });
  assert.deepEqual(parseSubscription({ active: false, format: "text" }, base), { ...base, active: false, format: "text" });
});

test("a change of frequency drops the old day", () => {
  const base = parseSubscription(weekly);
  assert.deepEqual(parseSubscription({ frequency: "monthly", month_day: 1 }, base), { ...base, frequency: "monthly", weekday: null, month_day: 1 });
  assert.deepEqual(parseSubscription({ frequency: "daily" }, base), { ...base, frequency: "daily", weekday: null });
  refused({ frequency: "monthly" }, "month_day", base);
});

test("a subscription keeps its saved report", () => {
  refused({ saved_report: "srp_000002" }, "saved_report", parseSubscription(weekly));
});
