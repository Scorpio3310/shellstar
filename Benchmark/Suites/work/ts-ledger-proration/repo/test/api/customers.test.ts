import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, issueInvoice, line, makeApp, post, recordPayment } from "../helpers.ts";

test("creates a customer with the defaults filled in", async () => {
  const t = makeApp();
  const reply = await post(t, "/v1/customers", { name: "Harbour Coffee", email: "ap@harbour.example", currency: "gbp" });
  assert.equal(reply.status, 201);
  assert.equal(reply.body.object, "customer");
  assert.match(reply.body.id, /^cus_/);
  assert.equal(reply.body.currency, "GBP");
  assert.equal(reply.body.locale, "en-US");
  assert.equal(reply.body.payment_terms_days, 30);
  assert.equal(reply.body.tax_exempt, false);
  assert.equal(reply.body.created_at, "2026-03-02T09:00:00.000Z");
});

test("keeps the address, tax id and locale it is given", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, {
    locale: "de-DE",
    currency: "EUR",
    tax_id: "DE811907980",
    address: { line1: "Hauptstraße 5", city: "Berlin", postal_code: "10115", country: "de" },
  });
  assert.equal(customer.locale, "de-DE");
  assert.deepEqual(customer.address, { line1: "Hauptstraße 5", line2: null, city: "Berlin", postal_code: "10115", country: "DE" });
  assert.equal((await get(t, `/v1/customers/${customer.id}`)).body.tax_id, "DE811907980");
});

test("refuses what it cannot use, naming the field", async () => {
  const t = makeApp();
  const cases: [Record<string, unknown>, string][] = [
    [{ email: "a@b.example", currency: "USD" }, "name"],
    [{ name: "A", email: "not-an-email", currency: "USD" }, "email"],
    [{ name: "A", email: "a@b.example", currency: "XYZ" }, "currency"],
    [{ name: "A", email: "a@b.example", currency: "USD", locale: "?!" }, "locale"],
    [{ name: "A", email: "a@b.example", currency: "USD", payment_terms_days: 400 }, "payment_terms_days"],
    [{ name: "A", email: "a@b.example", currency: "USD", address: { line1: "x", city: "y", postal_code: "1", country: "USA" } }, "address.country"],
    [{ name: "A", email: "a@b.example", currency: "USD", nickname: "x" }, "nickname"],
  ];
  for (const [body, param] of cases) {
    const reply = await post(t, "/v1/customers", body);
    assert.equal(reply.status, 400, param);
    assert.equal(reply.body.error.code, "invalid_parameter", param);
    assert.equal(reply.body.error.param, param);
  }
});

test("one customer per email address", async () => {
  const t = makeApp();
  await createCustomer(t, { email: "same@example.com" });
  const reply = await post(t, "/v1/customers", { name: "Again", email: "SAME@example.com", currency: "USD" });
  assert.equal(reply.status, 409);
  assert.equal(reply.body.error.code, "email_taken");
});

test("lists customers newest first, by page", async () => {
  const t = makeApp();
  for (let i = 0; i < 5; i += 1) {
    await createCustomer(t);
    t.clock.advance(1000);
  }
  const first = await get(t, "/v1/customers?per_page=2");
  assert.equal(first.body.total, 5);
  assert.deepEqual(first.body.data.map((c: { id: string }) => c.id), ["cus_000005", "cus_000004"]);
  const last = await get(t, "/v1/customers?per_page=2&page=3");
  assert.deepEqual(last.body.data.map((c: { id: string }) => c.id), ["cus_000001"]);
});

test("finds a customer by email", async () => {
  const t = makeApp();
  await createCustomer(t, { email: "one@example.com" });
  const wanted = await createCustomer(t, { email: "two@example.com" });
  const reply = await get(t, "/v1/customers?email=TWO@example.com");
  assert.deepEqual(reply.body.data.map((c: { id: string }) => c.id), [wanted.id]);
});

test("an unknown customer is not found", async () => {
  const t = makeApp();
  const reply = await get(t, "/v1/customers/cus_nope");
  assert.equal(reply.status, 404);
  assert.equal(reply.body.error.code, "not_found");
});

test("an archived customer is left out of the list and gets no new invoices", async () => {
  const t = makeApp();
  const kept = await createCustomer(t, { name: "Kept" });
  const gone = await createCustomer(t, { name: "Gone" });
  const archived = await post(t, `/v1/customers/${gone.id}/archive`);
  assert.equal(archived.status, 200);
  assert.equal(archived.body.archived_at, "2026-03-02T09:00:00.000Z");
  assert.deepEqual((await get(t, "/v1/customers")).body.data.map((c: { id: string }) => c.id), [kept.id]);
  assert.equal((await get(t, "/v1/customers?include_archived=true")).body.total, 2);
  const refused = await post(t, "/v1/invoices", { customer: gone.id, lines: [] });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.error.code, "customer_archived");
});

test("archiving again changes nothing", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  await post(t, `/v1/customers/${customer.id}/archive`);
  t.clock.advance(86_400_000);
  const again = await post(t, `/v1/customers/${customer.id}/archive`);
  assert.equal(again.status, 200);
  assert.equal(again.body.archived_at, "2026-03-02T09:00:00.000Z");
  assert.equal((await get(t, "/v1/events?type=customer.archived")).body.total, 1);
});

test("the balance is what is left to pay on open and written-off invoices", async () => {
  const t = makeApp();
  const customer = await createCustomer(t, { currency: "EUR" });
  const first = await issueInvoice(t, customer.id, [line("1", "100.00")]);
  const second = await issueInvoice(t, customer.id, [line("1", "40.00")]);
  await issueInvoice(t, customer.id, [line("1", "0")]);
  await recordPayment(t, first.id, "30.00");
  await post(t, `/v1/invoices/${second.id}/mark_uncollectible`);
  const balance = await get(t, `/v1/customers/${customer.id}/balance`);
  assert.deepEqual(balance.body, { object: "balance", customer: customer.id, currency: "EUR", amount_due: "110.00", open_invoices: 2 });
});
