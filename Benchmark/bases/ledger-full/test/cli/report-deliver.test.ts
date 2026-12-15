import { test } from "node:test";
import assert from "node:assert/strict";
import { runCli } from "../../src/cli/run.ts";
import type { Io } from "../../src/cli/io.ts";
import { manualClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { expectOk, get, post } from "../helpers.ts";
import { seedQuarter } from "../reports/fixtures.ts";

function io() {
  const out: string[] = [];
  const err: string[] = [];
  const value: Io = { out: (text) => out.push(text), err: (text) => err.push(text), env: {} };
  return { io: value, out: () => out.join(""), err: () => err.join("") };
}

test("ledger report deliver makes what is due, once", async () => {
  const { t } = await seedQuarter();
  const saved = (await expectOk(post(t, "/v1/saved_reports", { name: "Ageing", report: "aged-receivables", format: "csv" }), 201)).body.id;
  await expectOk(post(t, "/v1/report_subscriptions", { saved_report: saved, recipients: ["a@b.example", "c@d.example"], frequency: "weekly", weekday: 1 }), 201);
  await expectOk(post(t, "/v1/report_subscriptions", { saved_report: saved, recipients: ["e@f.example"], frequency: "monthly", month_day: 1 }), 201);

  const options = { store: t.store, clock: manualClock("2026-04-06T07:00:00.000Z"), ids: sequentialIds() };
  const first = io();
  assert.equal(await runCli(["report", "deliver"], first.io, options), 0);
  assert.equal(first.out(), "3 reports made for delivery, from 2 subscriptions.\n");

  const again = io();
  assert.equal(await runCli(["report", "deliver"], again.io, options), 0);
  assert.equal(again.out(), "No reports were due.\n");

  const deliveries = (await expectOk(get(t, "/v1/report_deliveries"))).body;
  assert.equal(deliveries.total, 3);
});

test("ledger report deliver takes no arguments", async () => {
  const { t } = await seedQuarter();
  const run = io();
  const code = await runCli(["report", "deliver", "now"], run.io, { store: t.store, clock: manualClock("2026-04-06T07:00:00.000Z"), ids: sequentialIds() });
  assert.notEqual(code, 0);
  assert.match(run.err(), /report deliver takes no arguments/);
});

test("the usage lists report deliver", async () => {
  const run = io();
  await runCli(["help"], run.io, {});
  assert.match(run.out(), /report deliver +make the deliveries of the subscriptions that are due/);
});
