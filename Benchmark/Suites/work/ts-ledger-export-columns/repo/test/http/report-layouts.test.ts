import { test } from "node:test";
import assert from "node:assert/strict";
import { call, del, get } from "../helpers.ts";
import { putLayout, seedQuarter } from "../reports/fixtures.ts";

test("a scope without a layout of its own shows what a run would use", async () => {
  const { t, harbour } = await seedQuarter();
  const reply = await get(t, `/v1/reports/aged-receivables/layouts/${harbour}`);
  assert.equal(reply.status, 200);
  assert.deepEqual(reply.body, {
    object: "report_layout",
    report: "aged-receivables",
    scope: harbour,
    saved: null,
    source: "report",
    columns: ["invoice_number", "customer_name", "currency", "issued_on", "due_date", "days_overdue", "current", "days_1_30", "days_31_60", "days_61_90", "days_over_90", "amount_due"],
  });
});

test("saves a customer's layout and gives it back", async () => {
  const { t, harbour } = await seedQuarter();
  const saved = await putLayout(t, "aged-receivables", harbour, { columns: ["due_date", "issued_on"], hidden: ["customer_name", "currency"] });
  assert.deepEqual(saved.body.saved, { id: "lay_000001", columns: ["due_date", "issued_on"], hidden: ["customer_name", "currency"], updated_at: "2026-03-31T09:00:00.000Z" });
  assert.equal(saved.body.source, "customer");
  assert.deepEqual(saved.body.columns.slice(0, 4), ["due_date", "issued_on", "invoice_number", "days_overdue"]);
  const again = await get(t, `/v1/reports/aged-receivables/layouts/${harbour}`);
  assert.deepEqual(again.body, saved.body);
});

test("the account's layout applies to customers without one", async () => {
  const { t, atlas } = await seedQuarter();
  await putLayout(t, "aged-receivables", "default", { hidden: ["days_overdue"] });
  const reply = await get(t, `/v1/reports/aged-receivables/layouts/${atlas}`);
  assert.equal(reply.body.saved, null);
  assert.equal(reply.body.source, "account");
  assert.equal(reply.body.columns.includes("days_overdue"), false);
});

test("lists a report's layouts and deletes one", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "aged-receivables", harbour, { columns: ["amount_due"] });
  await putLayout(t, "aged-receivables", "default", { hidden: ["currency"] });
  const list = await get(t, "/v1/reports/aged-receivables/layouts");
  assert.deepEqual(list.body.data.map((layout: { scope: string }) => layout.scope), ["default", harbour]);
  assert.equal((await del(t, `/v1/reports/aged-receivables/layouts/${harbour}`)).status, 204);
  assert.equal((await del(t, `/v1/reports/aged-receivables/layouts/${harbour}`)).status, 404);
  const after = await get(t, `/v1/reports/aged-receivables/layouts/${harbour}`);
  assert.equal(after.body.source, "account");
});

test("refuses layouts that do not fit the report", async () => {
  const { t, harbour } = await seedQuarter();
  const unknown = await call(t, "PUT", `/v1/reports/aged-receivables/layouts/${harbour}`, { columns: ["due_on"] });
  assert.equal(unknown.status, 400);
  assert.deepEqual(unknown.body.error, { code: "invalid_parameter", message: "aged-receivables has no column due_on", param: "columns" });
  const scope = await call(t, "PUT", "/v1/reports/aged-receivables/layouts/everyone", { columns: [] });
  assert.equal(scope.status, 400);
  assert.equal(scope.body.error.param, "scope");
  const nobody = await call(t, "PUT", "/v1/reports/aged-receivables/layouts/cus_999999", { columns: [] });
  assert.equal(nobody.status, 404);
  const report = await call(t, "PUT", "/v1/reports/nope/layouts/default", { columns: [] });
  assert.equal(report.status, 404);
});

test("layouts are kept in the store", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "sales-by-customer", harbour, { columns: ["total"] });
  assert.deepEqual(
    t.store.data().column_preferences.map((layout) => [layout.report, layout.customer_id, layout.columns]),
    [["sales-by-customer", harbour, ["total"]]],
  );
});
