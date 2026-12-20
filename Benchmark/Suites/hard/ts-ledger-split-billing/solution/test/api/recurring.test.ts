import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, makeApp, post } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";

async function retainer(t: TestApp, extra: Record<string, unknown> = {}) {
  const customer = await createCustomer(t);
  const reply = await post(t, "/v1/recurring", {
    customer: customer.id,
    lines: [{ description: "Support retainer", quantity: "1", unit_price: "750.00" }],
    interval: "monthly",
    start_on: "2026-01-31",
    ...extra,
  });
  assert.equal(reply.status, 201, reply.text);
  return { customer, schedule: reply.body };
}

test("a schedule starts on its start date", async () => {
  const t = makeApp();
  const { schedule } = await retainer(t);
  assert.equal(schedule.next_run_on, "2026-01-31");
  assert.equal(schedule.active, true);
  assert.equal(schedule.auto_finalize, false);
});

test("running catches up one invoice per missed month, keeping to the month's end", async () => {
  const t = makeApp();
  const { schedule } = await retainer(t);
  const run = await post(t, "/v1/recurring/run?as_of=2026-04-01");
  assert.equal(run.body.data.length, 3);
  assert.ok(run.body.data.every((entry: { status: string }) => entry.status === "draft"));
  const after = (await get(t, `/v1/recurring/${schedule.id}`)).body;
  assert.equal(after.next_run_on, "2026-04-30");
  assert.equal(after.last_invoice, run.body.data[2].invoice);
  const memos = [];
  for (const entry of run.body.data) memos.push((await get(t, `/v1/invoices/${entry.invoice}`)).body.memo);
  assert.deepEqual(memos, ["Period from 2026-01-31", "Period from 2026-02-28", "Period from 2026-03-31"]);
});

test("a second run the same day makes nothing", async () => {
  const t = makeApp();
  await retainer(t);
  await post(t, "/v1/recurring/run?as_of=2026-02-01");
  assert.deepEqual((await post(t, "/v1/recurring/run?as_of=2026-02-01")).body.data, []);
});

test("auto-finalized invoices are issued at once", async () => {
  const t = makeApp();
  await retainer(t, { auto_finalize: true, interval: "quarterly" });
  const run = await post(t, "/v1/recurring/run?as_of=2026-03-02");
  assert.deepEqual(run.body.data.map((entry: { status: string }) => entry.status), ["open"]);
});

test("a paused schedule makes nothing until resumed, and one past its end stops", async () => {
  const t = makeApp();
  const { schedule } = await retainer(t, { end_on: "2026-02-28" });
  await post(t, `/v1/recurring/${schedule.id}/pause`);
  assert.deepEqual((await post(t, "/v1/recurring/run?as_of=2026-12-31")).body.data, []);
  await post(t, `/v1/recurring/${schedule.id}/resume`);
  assert.equal((await post(t, "/v1/recurring/run?as_of=2026-12-31")).body.data.length, 2);
  assert.equal((await get(t, `/v1/recurring/${schedule.id}`)).body.active, false);
});

test("a schedule needs lines and a known interval", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const base = { customer: customer.id, start_on: "2026-01-01", interval: "monthly", lines: [{ description: "x", quantity: "1", unit_price: "1" }] };
  assert.equal((await post(t, "/v1/recurring", { ...base, lines: [] })).body.error.param, "lines");
  assert.equal((await post(t, "/v1/recurring", { ...base, interval: "weekly" })).body.error.param, "interval");
  assert.equal((await post(t, "/v1/recurring", { ...base, end_on: "2025-12-31" })).body.error.param, "end_on");
});

test("a schedule's lines are checked when it is made, as an invoice's are", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const lines = [{ description: "Hosting", quantity: "1", unit_price: "20.00" }, { description: "Backups", quantity: "1", unit_price: "5.00", tax_rate: "txr_missing" }];
  const schedule = await post(t, "/v1/recurring", { customer: customer.id, start_on: "2026-04-01", interval: "monthly", lines });
  const invoice = await post(t, "/v1/invoices", { customer: customer.id, lines });
  assert.equal(schedule.status, 400);
  assert.deepEqual(schedule.body, invoice.body);
  assert.equal(schedule.body.error.param, "lines[1].tax_rate");
  assert.deepEqual((await get(t, "/v1/recurring")).body.data, []);
});
