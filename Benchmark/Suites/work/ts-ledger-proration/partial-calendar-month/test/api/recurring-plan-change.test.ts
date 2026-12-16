import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createTaxRate, get, makeApp, post } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";

const plan = (description: string, unitPrice: string, taxRate: string | null = null) => ({ description, quantity: "1", unit_price: unitPrice, tax_rate: taxRate });

/** A schedule that has invoiced its first period, which starts on `startOn`. */
async function invoiced(t: TestApp, lines: unknown[], startOn: string, extra: Record<string, unknown> = {}) {
  const customer = await createCustomer(t);
  const schedule = (await post(t, "/v1/recurring", { customer: customer.id, lines, interval: "monthly", start_on: startOn, ...extra })).body;
  const run = await post(t, `/v1/recurring/run?as_of=${startOn}`);
  return { schedule, invoice: run.body.data[0].invoice as string };
}

const change = (t: TestApp, id: string, body: unknown) => post(t, `/v1/recurring/${id}/change_plan`, body);

test("an upgrade mid-month credits the old plan and charges the new one for the days left", async () => {
  const t = makeApp();
  const { schedule } = await invoiced(t, [plan("Team plan", "300.00")], "2026-03-01");
  const reply = await change(t, schedule.id, { lines: [plan("Business plan", "500.00")], effective_on: "2026-03-17" });
  assert.equal(reply.status, 200, reply.text);
  assert.deepEqual(reply.body.period, { start_on: "2026-03-01", end_on: "2026-03-31", days: 31, days_left: 15 });
  assert.deepEqual(reply.body.invoice.lines.map((line: { description: string; amount: string }) => [line.description, line.amount]), [
    ["Unused time on Team plan from 2026-03-17 to 2026-03-31", "-145.16"],
    ["Remaining time on Business plan from 2026-03-17 to 2026-03-31", "241.94"],
  ]);
  assert.equal(reply.body.invoice.total, "96.78");
  assert.equal(reply.body.credit_note, null);
  assert.equal((await get(t, `/v1/recurring/${schedule.id}`)).body.lines[0].description, "Business plan");
});

test("the credit is rounded once and split by largest remainder", async () => {
  const t = makeApp();
  const { schedule } = await invoiced(t, [plan("A", "100.00"), plan("B", "100.00"), plan("C", "100.00")], "2026-03-01");
  const reply = await change(t, schedule.id, { lines: [plan("D", "400.00")], effective_on: "2026-03-17" });
  assert.deepEqual(reply.body.invoice.lines.map((line: { amount: string }) => line.amount), ["-48.39", "-48.39", "-48.38", "193.55"]);
  assert.equal(reply.body.invoice.total, "48.39");
});

test("periods are counted in the calendar days of the schedule's own period", async () => {
  const t = makeApp();
  const { schedule } = await invoiced(t, [plan("Team plan", "300.00")], "2026-02-01");
  const reply = await change(t, schedule.id, { lines: [plan("Business plan", "500.00")], effective_on: "2026-02-15" });
  assert.deepEqual(reply.body.period, { start_on: "2026-02-01", end_on: "2026-02-28", days: 28, days_left: 14 });
  assert.equal(reply.body.invoice.total, "100.00");
});

test("a downgrade credits the period's invoice, and is refused when the invoice cannot take it", async () => {
  const t = makeApp();
  const vat = await createTaxRate(t, "20");
  const open = await invoiced(t, [plan("Team plan", "300.00", vat.id)], "2026-03-01", { auto_finalize: true });
  const reply = await change(t, open.schedule.id, { lines: [plan("Starter plan", "100.00", vat.id)], effective_on: "2026-03-17" });
  assert.equal(reply.body.invoice, null);
  assert.equal(reply.body.credit_note.amount, "116.12");
  assert.equal(reply.body.credit_note.invoice, open.invoice);
  assert.equal((await get(t, `/v1/invoices/${open.invoice}`)).body.amount_due, "243.88");

  const draft = await invoiced(t, [plan("Team plan", "300.00")], "2026-03-01");
  const refused = await change(t, draft.schedule.id, { lines: [plan("Starter plan", "100.00")], effective_on: "2026-03-17" });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.error.code, "invoice_not_creditable");
  assert.equal((await get(t, `/v1/recurring/${draft.schedule.id}`)).body.lines[0].description, "Team plan");
});

test("nothing is prorated from the next run on, and dates before the period are refused", async () => {
  const t = makeApp();
  const { schedule } = await invoiced(t, [plan("Team plan", "300.00")], "2026-03-01");
  const later = await change(t, schedule.id, { lines: [plan("Business plan", "500.00")], effective_on: "2026-04-01" });
  assert.deepEqual([later.body.period, later.body.invoice, later.body.credit_note], [null, null, null]);
  const early = await change(t, schedule.id, { lines: [plan("Team plan", "300.00")], effective_on: "2026-02-28" });
  assert.equal(early.status, 400);
  assert.equal(early.body.error.param, "effective_on");
});
