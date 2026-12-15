import { test } from "node:test";
import assert from "node:assert/strict";
import { call, createCustomer, get, issueInvoice, line, makeApp } from "../helpers.ts";

const once = { "idempotency-key": "payment-7f3a-2026-03-02" };

test("a retried POST with the same key gets the first answer and acts once", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "100.00")]);
  const body = { invoice: invoice.id, amount: "40.00", method: "card" };
  const first = await call(t, "POST", "/v1/payments", body, once);
  const second = await call(t, "POST", "/v1/payments", body, once);
  assert.equal(first.status, 201);
  assert.equal(second.status, 201);
  assert.deepEqual(second.body, first.body);
  assert.equal(second.headers["idempotent-replayed"], "true");
  assert.equal(first.headers["idempotent-replayed"], undefined);
  assert.equal((await get(t, `/v1/invoices/${invoice.id}`)).body.amount_paid, "40.00");
});

test("the same key with another body is refused", async () => {
  const t = makeApp();
  await call(t, "POST", "/v1/customers", { name: "A", email: "a@example.com", currency: "USD" }, once);
  const reply = await call(t, "POST", "/v1/customers", { name: "B", email: "b@example.com", currency: "USD" }, once);
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "idempotency_key_reused");
});

test("failures are not kept, so a corrected request can use the key", async () => {
  const t = makeApp();
  const bad = await call(t, "POST", "/v1/customers", { name: "A", email: "nope", currency: "USD" }, once);
  assert.equal(bad.status, 400);
  const good = await call(t, "POST", "/v1/customers", { name: "A", email: "a@example.com", currency: "USD" }, once);
  assert.equal(good.status, 201);
});

test("keys are forgotten after a day", async () => {
  const t = makeApp();
  const body = { name: "A", email: "a@example.com", currency: "USD" };
  await call(t, "POST", "/v1/customers", body, once);
  t.clock.advance(24 * 3_600_000 + 1000);
  const later = await call(t, "POST", "/v1/customers", body, once);
  assert.equal(later.status, 409);
  assert.equal(later.body.error.code, "email_taken");
  assert.equal(t.store.idempotency.count(), 0);
});

test("a key must be printable and not too long", async () => {
  const t = makeApp();
  for (const key of ["has space", "x".repeat(256), ""]) {
    const reply = await call(t, "POST", "/v1/customers", {}, { "idempotency-key": key });
    assert.equal(reply.status, 400, JSON.stringify(key));
    assert.equal(reply.body.error.code, "invalid_idempotency_key");
  }
});
