import { test } from "node:test";
import assert from "node:assert/strict";
import { del, expectOk, get, patch, post } from "../helpers.ts";
import { at, seedQuarter } from "../reports/fixtures.ts";

test("saves a report under a name and runs it", async () => {
  const { t, harbour } = await seedQuarter();
  const created = await expectOk(post(t, "/v1/saved_reports", { name: "Harbour's ageing", report: "aged-receivables", customer: harbour, format: "csv" }), 201);
  assert.deepEqual(created.body, {
    id: "srp_000001",
    object: "saved_report",
    name: "Harbour's ageing",
    report: "aged-receivables",
    period: null,
    from: null,
    to: null,
    as_of: null,
    customer: harbour,
    currency: null,
    format: "csv",
    created_at: "2026-03-31T09:00:00.000Z",
    updated_at: "2026-03-31T09:00:00.000Z",
  });
  const run = await expectOk(get(t, "/v1/saved_reports/srp_000001/run"));
  assert.equal(run.headers["content-type"], "text/csv; charset=utf-8");
  assert.deepEqual(run.text.split("\r\n").slice(1, 4).map((line) => line.split(",")[0]), ["INV-2026-0001", "INV-2026-0004", "INV-2026-0006"]);
  const json = await expectOk(get(t, "/v1/saved_reports/srp_000001/run?format=json"));
  assert.equal(JSON.parse(json.text).customer, harbour);
});

test("a relative period moves with the day it runs", async () => {
  const { t } = await seedQuarter();
  await expectOk(post(t, "/v1/saved_reports", { name: "Last month's sales", report: "sales-by-customer", period: "last_month", format: "json" }), 201);
  const march = JSON.parse((await expectOk(get(t, "/v1/saved_reports/srp_000001/run"))).text);
  assert.deepEqual([march.from, march.to], ["2026-02-01", "2026-02-28"]);
  assert.deepEqual(march.rows.map((row: { customer_name: string }) => row.customer_name), ["Atlas Freight", "Harbour Coffee"]);
  at(t, "2026-04-02");
  const april = JSON.parse((await expectOk(get(t, "/v1/saved_reports/srp_000001/run"))).text);
  assert.deepEqual([april.from, april.to], ["2026-03-01", "2026-03-31"]);
});

test("changes a saved report, but not which report it is", async () => {
  const { t } = await seedQuarter();
  await expectOk(post(t, "/v1/saved_reports", { name: "Sales", report: "sales-by-customer", period: "this_year" }), 201);
  const changed = await expectOk(patch(t, "/v1/saved_reports/srp_000001", { from: "2026-01-01", to: "2026-01-31", format: "text" }));
  assert.deepEqual([changed.body.period, changed.body.from, changed.body.to, changed.body.format], [null, "2026-01-01", "2026-01-31", "text"]);
  const refused = await patch(t, "/v1/saved_reports/srp_000001", { report: "tax-summary" });
  assert.equal(refused.status, 400);
  assert.equal(refused.body.error.param, "report");
});

test("refuses parameters the report does not take", async () => {
  const { t } = await seedQuarter();
  const period = await post(t, "/v1/saved_reports", { name: "Ageing", report: "aged-receivables", period: "last_month" });
  assert.equal(period.status, 400);
  assert.equal(period.body.error.message, "aged-receivables does not take a period");
  const both = await post(t, "/v1/saved_reports", { name: "Sales", report: "sales-by-customer", period: "last_month", from: "2026-01-01", to: "2026-01-31" });
  assert.equal(both.status, 400);
  const unknown = await post(t, "/v1/saved_reports", { name: "P&L", report: "profit-and-loss" });
  assert.equal(unknown.status, 404);
  const customer = await post(t, "/v1/saved_reports", { name: "Nobody", report: "aged-receivables", customer: "cus_999999" });
  assert.equal(customer.status, 400);
  assert.equal(customer.body.error.param, "customer");
});

test("names are unique, without regard to case", async () => {
  const { t } = await seedQuarter();
  await expectOk(post(t, "/v1/saved_reports", { name: "Ageing", report: "aged-receivables" }), 201);
  const again = await post(t, "/v1/saved_reports", { name: "AGEING", report: "customer-balances" });
  assert.equal(again.status, 409);
  assert.equal(again.body.error.code, "name_taken");
});

test("lists saved reports, newest first, and deletes them", async () => {
  const { t } = await seedQuarter();
  await expectOk(post(t, "/v1/saved_reports", { name: "Ageing", report: "aged-receivables" }), 201);
  t.clock.advance(1000);
  await expectOk(post(t, "/v1/saved_reports", { name: "Sales", report: "sales-by-customer" }), 201);
  const list = await expectOk(get(t, "/v1/saved_reports"));
  assert.deepEqual(list.body.data.map((saved: { name: string }) => saved.name), ["Sales", "Ageing"]);
  assert.equal(list.body.total, 2);
  const filtered = await expectOk(get(t, "/v1/saved_reports?report=aged-receivables"));
  assert.deepEqual(filtered.body.data.map((saved: { name: string }) => saved.name), ["Ageing"]);
  assert.equal((await del(t, "/v1/saved_reports/srp_000001")).status, 204);
  assert.equal((await get(t, "/v1/saved_reports/srp_000001")).status, 404);
  assert.equal(t.store.data().saved_reports.length, 1);
});
