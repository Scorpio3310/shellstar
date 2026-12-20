import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("a statement runs the balance through the period", async () => {
  const t = makeApp({ now: "2026-02-10T09:00:00.000Z" });
  const customer = await createCustomer(t, { name: "Harbour Coffee", currency: "GBP", locale: "en-GB" });
  await issueInvoice(t, customer.id, [line("1", "100.00")]);
  t.clock.set("2026-03-05T09:00:00.000Z");
  const march = await issueInvoice(t, customer.id, [line("1", "250.00")]);
  await createDraft(t, customer.id, [line("1", "999")]);
  t.clock.set("2026-03-12T09:00:00.000Z");
  await recordPayment(t, march.id, "150.00", { reference: "BACS-77" });
  t.clock.set("2026-03-20T09:00:00.000Z");
  await post(t, "/v1/credit_notes", { invoice: march.id, amount: "20.00", reason: "Short delivery" });
  const reply = await get(t, `/v1/customers/${customer.id}/statement?from=2026-03-01&to=2026-03-31`);
  assert.equal(reply.status, 200);
  assert.equal(reply.body.opening_balance, "100.00");
  assert.deepEqual(
    reply.body.entries.map((e: Record<string, string>) => [e.date, e.kind, e.reference, e.amount, e.balance]),
    [
      ["2026-03-05", "invoice", "INV-2026-0002", "250.00", "350.00"],
      ["2026-03-12", "payment", "BACS-77", "-150.00", "200.00"],
      ["2026-03-20", "credit_note", "CN-2026-0001", "-20.00", "180.00"],
    ],
  );
  assert.equal(reply.body.closing_balance, "180.00");
});

test("prints a statement as text", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { name: "Harbour Coffee", currency: "GBP", locale: "en-GB" });
  await issueInvoice(t, customer.id, [line("1", "80.00")]);
  const reply = await get(t, `/v1/customers/${customer.id}/statement?from=2026-03-01&to=2026-03-31&format=text`);
  assert.match(reply.text, /^Statement for Harbour Coffee$/m);
  assert.match(reply.text, /^1 Mar 2026 to 31 Mar 2026$/m);
  assert.match(reply.text, /^2026-03-02 +Invoice INV-2026-0001 +£80\.00 +£80\.00$/m);
  assert.match(reply.text, /Closing balance +£80\.00$/m);
});

test("void invoices are left out", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "80.00")]);
  await post(t, `/v1/invoices/${invoice.id}/void`);
  const reply = await get(t, `/v1/customers/${customer.id}/statement?from=2026-01-01&to=2026-12-31`);
  assert.deepEqual(reply.body.entries, []);
  assert.equal(reply.body.closing_balance, "0.00");
});

test("both ends of the period are required", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  assert.equal((await get(t, `/v1/customers/${customer.id}/statement?to=2026-12-31`)).body.error.param, "from");
  assert.equal((await get(t, `/v1/customers/${customer.id}/statement?from=2026-01-01`)).body.error.param, "to");
});
