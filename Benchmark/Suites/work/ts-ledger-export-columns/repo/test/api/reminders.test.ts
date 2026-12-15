import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";
import { reminderLevel } from "../../src/reminders/schedule.ts";

test("reminders get firmer the longer an invoice is overdue", () => {
  assert.equal(reminderLevel(0), null);
  assert.equal(reminderLevel(1), "gentle");
  assert.equal(reminderLevel(13), "gentle");
  assert.equal(reminderLevel(14), "firm");
  assert.equal(reminderLevel(29), "firm");
  assert.equal(reminderLevel(30), "final");
  assert.equal(reminderLevel(400), "final");
});

test("lists overdue invoices, the longest overdue first", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", payment_terms_days: 14 });
  const older = await issueInvoice(t, customer.id, [line("1", "100.00")]);
  t.clock.set("2026-03-20T09:00:00.000Z");
  const newer = await issueInvoice(t, customer.id, [line("1", "40.00")]);
  t.clock.set("2026-04-20T09:00:00.000Z");
  await issueInvoice(t, customer.id, [line("1", "5.00")]);
  const reply = await get(t, "/v1/reminders?as_of=2026-04-20");
  assert.deepEqual(
    reply.body.data.map((r: Record<string, unknown>) => [r.invoice, r.days_overdue, r.level, r.amount_due]),
    [[older.id, 35, "final", "100.00"], [newer.id, 17, "firm", "40.00"]],
  );
  assert.equal(reply.body.data[0].subject, "Final notice: invoice INV-2026-0001, $100.00 overdue");
});

test("the text says what is owed and since when", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", currency: "GBP", locale: "en-GB", payment_terms_days: 14 });
  const invoice = await issueInvoice(t, customer.id, [line("1", "100.00")]);
  await recordPayment(t, invoice.id, "60.00");
  const [reminder] = (await get(t, "/v1/reminders?as_of=2026-03-19")).body.data;
  assert.equal(reminder.level, "gentle");
  assert.equal(
    reminder.text,
    [
      "Hello Harbour Coffee,",
      "",
      "This is a friendly reminder that the invoice below is now past its due date.",
      "",
      "  Invoice:     INV-2026-0001",
      "  Due date:    16 Mar 2026 (3 days ago)",
      "  Amount due:  £40.00",
      "",
      "If you have already paid, please ignore this message.",
      "",
      "Brightside Studio",
      "",
    ].join("\n"),
  );
});

test("paid invoices need no reminder", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { payment_terms_days: 0 });
  const invoice = await issueInvoice(t, customer.id, [line("1", "10.00")]);
  await recordPayment(t, invoice.id, "10.00");
  assert.deepEqual((await get(t, "/v1/reminders?as_of=2026-06-01")).body.data, []);
});

test("sending queues one email per level, however often it runs", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", email: "ap@harbour.example", payment_terms_days: 0 });
  const invoice = await issueInvoice(t, customer.id, [line("1", "70.00")]);
  const first = await post(t, "/v1/reminders/send?as_of=2026-03-05");
  assert.deepEqual(first.body.data.map((r: Record<string, unknown>) => [r.invoice, r.level]), [[invoice.id, "gentle"]]);
  const message = (await get(t, `/v1/outbox/${first.body.data[0].message}`)).body;
  assert.equal(message.to, "ap@harbour.example");
  assert.equal(message.subject, "Reminder: invoice INV-2026-0001, $70.00 overdue");
  assert.deepEqual((await post(t, "/v1/reminders/send?as_of=2026-03-10")).body.data, []);
  const firm = await post(t, "/v1/reminders/send?as_of=2026-03-20");
  assert.deepEqual(firm.body.data.map((r: { level: string }) => r.level), ["firm"]);
  const events = await get(t, `/v1/events?type=invoice.reminded&subject=${invoice.id}`);
  assert.deepEqual(events.body.data.map((e: { data: { level: string } }) => e.data.level), ["firm", "gentle"]);
});
