import { test } from "node:test";
import assert from "node:assert/strict";
import { del, expectOk, get, patch, post } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";
import { seedQuarter } from "../reports/fixtures.ts";

async function ageing(t: TestApp, extra: Record<string, unknown> = {}): Promise<string> {
  return (await expectOk(post(t, "/v1/saved_reports", { name: "Ageing", report: "aged-receivables", format: "csv", ...extra }), 201)).body.id;
}

async function subscribe(t: TestApp, body: Record<string, unknown>) {
  return (await expectOk(post(t, "/v1/report_subscriptions", body), 201)).body;
}

const deliver = async (t: TestApp) => (await expectOk(post(t, "/v1/report_subscriptions/deliver"))).body.data;

test("a weekly subscription is first due on its next weekday", async () => {
  const { t } = await seedQuarter();
  const saved = await ageing(t);
  const subscription = await subscribe(t, { saved_report: saved, recipients: ["ap@brightside.example"], frequency: "weekly", weekday: 1 });
  assert.equal(subscription.object, "report_subscription");
  assert.equal(subscription.saved_report, saved);
  assert.equal(subscription.next_run_on, "2026-04-06");
  assert.equal(subscription.last_run_on, null);
  assert.equal(subscription.format, "csv");
  assert.equal(subscription.active, true);
});

test("a subscription to a saved report that is not there is refused", async () => {
  const { t } = await seedQuarter();
  const reply = await post(t, "/v1/report_subscriptions", { saved_report: "srp_999999", recipients: ["a@b.example"], frequency: "daily" });
  assert.equal(reply.status, 400);
  assert.equal(reply.body.error.param, "saved_report");
});

test("nothing is delivered before it is due", async () => {
  const { t } = await seedQuarter();
  await subscribe(t, { saved_report: await ageing(t), recipients: ["a@b.example"], frequency: "weekly", weekday: 1 });
  assert.deepEqual(await deliver(t), []);
});

test("a due subscription makes one delivery per recipient, and moves on a week", async () => {
  const { t } = await seedQuarter();
  const subscription = await subscribe(t, { saved_report: await ageing(t), recipients: ["ap@brightside.example", "owner@brightside.example"], frequency: "weekly", weekday: 1 });
  t.clock.set("2026-04-06T07:00:00.000Z");
  const made = await deliver(t);
  assert.deepEqual(
    made.map((delivery: any) => [delivery.to, delivery.subject, delivery.file_name, delivery.content_type]),
    [
      ["ap@brightside.example", "Ageing: Aged receivables, As of 6 Apr 2026", "aged-receivables-2026-04-06.csv", "text/csv; charset=utf-8"],
      ["owner@brightside.example", "Ageing: Aged receivables, As of 6 Apr 2026", "aged-receivables-2026-04-06.csv", "text/csv; charset=utf-8"],
    ],
  );
  assert.equal("body" in made[0], false);
  const after = (await expectOk(get(t, `/v1/report_subscriptions/${subscription.id}`))).body;
  assert.equal(after.last_run_on, "2026-04-06");
  assert.equal(after.next_run_on, "2026-04-13");
  assert.deepEqual(await deliver(t), []);
});

test("a delivery holds the report as it was run", async () => {
  const { t } = await seedQuarter();
  await subscribe(t, { saved_report: await ageing(t, { as_of: "2026-03-31" }), recipients: ["a@b.example"], frequency: "daily" });
  const [made] = await deliver(t);
  const delivery = (await expectOk(get(t, `/v1/report_deliveries/${made.id}`))).body;
  const lines = delivery.body.split("\r\n");
  assert.equal(lines[0], "invoice_number,customer_name,currency,issued_on,due_date,days_overdue,current,days_1_30,days_31_60,days_61_90,days_over_90,amount_due");
  assert.equal(lines[1], "INV-2026-0003,Atlas Freight,GBP,2026-02-10,2026-03-12,19,0.00,400.00,0.00,0.00,0.00,400.00");
  assert.equal(delivery.size, Buffer.byteLength(delivery.body, "utf8"));
});

test("a subscription can send text instead", async () => {
  const { t } = await seedQuarter();
  const saved = (await expectOk(post(t, "/v1/saved_reports", { name: "Balances", report: "customer-balances", currency: "GBP" }), 201)).body.id;
  await subscribe(t, { saved_report: saved, recipients: ["a@b.example"], frequency: "daily", format: "text" });
  const [made] = await deliver(t);
  assert.equal(made.file_name, null);
  const delivery = (await expectOk(get(t, `/v1/report_deliveries/${made.id}`))).body;
  assert.match(delivery.body, /^Customer balances\nAs of 31 Mar 2026, in GBP\n/);
});

test("weeks missed are delivered once, and the schedule carries on from today", async () => {
  const { t } = await seedQuarter();
  const subscription = await subscribe(t, { saved_report: await ageing(t), recipients: ["a@b.example"], frequency: "weekly", weekday: 1 });
  t.clock.set("2026-04-29T07:00:00.000Z");
  assert.equal((await deliver(t)).length, 1);
  const after = (await expectOk(get(t, `/v1/report_subscriptions/${subscription.id}`))).body;
  assert.equal(after.last_run_on, "2026-04-29");
  assert.equal(after.next_run_on, "2026-05-04");
});

test("a subscription that is off is not delivered, and turning it on counts from today", async () => {
  const { t } = await seedQuarter();
  const subscription = await subscribe(t, { saved_report: await ageing(t), recipients: ["a@b.example"], frequency: "monthly", month_day: 1 });
  assert.equal(subscription.next_run_on, "2026-04-01");
  await expectOk(patch(t, `/v1/report_subscriptions/${subscription.id}`, { active: false }));
  t.clock.set("2026-05-20T07:00:00.000Z");
  assert.deepEqual(await deliver(t), []);
  const on = (await expectOk(patch(t, `/v1/report_subscriptions/${subscription.id}`, { active: true }))).body;
  assert.equal(on.next_run_on, "2026-06-01");
});

test("changing the schedule moves the next run", async () => {
  const { t } = await seedQuarter();
  const subscription = await subscribe(t, { saved_report: await ageing(t), recipients: ["a@b.example"], frequency: "weekly", weekday: 1 });
  const changed = (await expectOk(patch(t, `/v1/report_subscriptions/${subscription.id}`, { frequency: "monthly", month_day: 15 }))).body;
  assert.equal(changed.weekday, null);
  assert.equal(changed.month_day, 15);
  assert.equal(changed.next_run_on, "2026-04-15");
  const recipients = (await expectOk(patch(t, `/v1/report_subscriptions/${subscription.id}`, { recipients: ["c@d.example"] }))).body;
  assert.equal(recipients.next_run_on, "2026-04-15");
});

test("a subscription whose saved report was deleted is turned off", async () => {
  const { t } = await seedQuarter();
  const saved = await ageing(t);
  const subscription = await subscribe(t, { saved_report: saved, recipients: ["a@b.example"], frequency: "daily" });
  await expectOk(del(t, `/v1/saved_reports/${saved}`), 204);
  assert.deepEqual(await deliver(t), []);
  assert.equal((await expectOk(get(t, `/v1/report_subscriptions/${subscription.id}`))).body.active, false);
});

test("lists subscriptions and deliveries, newest first, and filters them", async () => {
  const { t } = await seedQuarter();
  const first = await ageing(t);
  const second = (await expectOk(post(t, "/v1/saved_reports", { name: "Sales", report: "sales-by-customer", period: "this_month" }), 201)).body.id;
  const a = await subscribe(t, { saved_report: first, recipients: ["a@b.example"], frequency: "daily" });
  t.clock.set("2026-03-31T10:00:00.000Z");
  const b = await subscribe(t, { saved_report: second, recipients: ["a@b.example", "c@d.example"], frequency: "daily" });
  const list = (await expectOk(get(t, "/v1/report_subscriptions"))).body;
  assert.deepEqual(list.data.map((s: any) => s.id), [b.id, a.id]);
  assert.equal(list.total, 2);
  const filtered = (await expectOk(get(t, `/v1/report_subscriptions?saved_report=${first}`))).body;
  assert.deepEqual(filtered.data.map((s: any) => s.id), [a.id]);
  await deliver(t);
  const deliveries = (await expectOk(get(t, `/v1/report_deliveries?subscription=${b.id}`))).body;
  assert.equal(deliveries.total, 2);
  assert.deepEqual(deliveries.data.map((d: any) => d.report), ["sales-by-customer", "sales-by-customer"]);
  assert.equal((await expectOk(get(t, "/v1/report_deliveries?per_page=1"))).body.data.length, 1);
});

test("a subscription can be deleted", async () => {
  const { t } = await seedQuarter();
  const subscription = await subscribe(t, { saved_report: await ageing(t), recipients: ["a@b.example"], frequency: "daily" });
  await expectOk(del(t, `/v1/report_subscriptions/${subscription.id}`), 204);
  assert.equal((await get(t, `/v1/report_subscriptions/${subscription.id}`)).status, 404);
  assert.equal((await get(t, "/v1/report_deliveries/rdl_999999")).status, 404);
});
