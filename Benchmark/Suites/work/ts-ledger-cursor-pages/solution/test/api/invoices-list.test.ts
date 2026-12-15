import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, get, issueInvoice, line, makeApp } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";

const ids = (reply: { body: { data: { id: string }[] } }) => reply.body.data.map((invoice) => invoice.id);

async function invoicesOverTime(t: TestApp, count: number) {
  const customer = await createCustomer(t);
  const made = [];
  for (let i = 0; i < count; i += 1) {
    made.push(await createDraft(t, customer.id, [line("1", `${i + 1}.00`)]));
    t.clock.advance(60_000);
  }
  return { customer, made };
}

test("lists invoices newest first, 20 at a time, with the cursor of the next page", async () => {
  const t = makeApp();
  const { made } = await invoicesOverTime(t, 25);
  const reply = await get(t, "/v1/invoices");
  assert.equal(reply.status, 200);
  assert.equal(reply.body.data.length, 20);
  assert.equal(reply.body.data[0].id, made[24].id);
  assert.equal(reply.headers["deprecation"], undefined);
  const next = await get(t, `/v1/invoices?cursor=${encodeURIComponent(reply.body.next_cursor)}`);
  assert.deepEqual(ids(next), made.slice(0, 5).map((invoice) => invoice.id).reverse());
  assert.equal(next.body.next_cursor, null);
});

test("page numbers still work, marked as deprecated", async () => {
  const t = makeApp();
  const { made } = await invoicesOverTime(t, 25);
  const reply = await get(t, "/v1/invoices?page=1");
  assert.equal(reply.status, 200);
  assert.equal(reply.body.page, 1);
  assert.equal(reply.body.per_page, 20);
  assert.equal(reply.body.total, 25);
  assert.equal(reply.body.data.length, 20);
  assert.equal(reply.body.data[0].id, made[24].id);
  assert.equal(reply.headers["deprecation"], "true");
});

test("pages through with page and per_page", async () => {
  const t = makeApp();
  const { made } = await invoicesOverTime(t, 5);
  assert.deepEqual(ids(await get(t, "/v1/invoices?per_page=2&page=1")), [made[4].id, made[3].id]);
  assert.deepEqual(ids(await get(t, "/v1/invoices?per_page=2&page=2")), [made[2].id, made[1].id]);
  assert.deepEqual(ids(await get(t, "/v1/invoices?per_page=2&page=3")), [made[0].id]);
  assert.deepEqual(ids(await get(t, "/v1/invoices?per_page=2&page=4")), []);
});

test("invoices made at the same instant come larger id first", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const a = await createDraft(t, customer.id, []);
  const b = await createDraft(t, customer.id, []);
  assert.deepEqual(ids(await get(t, "/v1/invoices")), [b.id, a.id]);
});

test("filters by status and customer", async () => {
  const t = makeApp();
  const one = await createCustomer(t);
  const two = await createCustomer(t);
  const open = await issueInvoice(t, one.id, [line("1", "10")]);
  await createDraft(t, one.id, [line("1", "10")]);
  const other = await issueInvoice(t, two.id, [line("1", "10")]);
  assert.deepEqual(ids(await get(t, "/v1/invoices?status=open")).sort(), [open.id, other.id].sort());
  assert.deepEqual(ids(await get(t, `/v1/invoices?status=open&customer=${one.id}`)), [open.id]);
  assert.deepEqual(ids(await get(t, `/v1/invoices?customer=${two.id}`)), [other.id]);
});

test("refuses pages it cannot give", async () => {
  const t = makeApp();
  for (const [query, param] of [["per_page=0", "per_page"], ["per_page=101", "per_page"], ["per_page=ten", "per_page"], ["page=0", "page"], ["page=-1", "page"], ["status=late", "status"]]) {
    const reply = await get(t, `/v1/invoices?${query}`);
    assert.equal(reply.status, 400, query);
    assert.equal(reply.body.error.code, "invalid_parameter", query);
    assert.equal(reply.body.error.param, param, query);
  }
  assert.equal((await get(t, "/v1/invoices?per_page=100")).status, 200);
});
