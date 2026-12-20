import { test } from "node:test";
import assert from "node:assert/strict";
import { call, expectOk, post } from "../../helpers.ts";
import { at, putLayout, report, rows, seedQuarter } from "../fixtures.ts";

const QUARTER = { from: "2026-01-01", to: "2026-03-31" };

test("the register lists every invoice in number order, void ones without amounts", async () => {
  const { t } = await seedQuarter();
  const found = await rows(t, "invoice-register", QUARTER);
  assert.deepEqual(
    found.map((row) => [row.invoice_number, row.status, row.total]),
    [
      ["INV-2026-0001", "open", "360.00"],
      ["INV-2026-0002", "uncollectible", "120.00"],
      ["INV-2026-0003", "open", "480.00"],
      ["INV-2026-0004", "open", "30.00"],
      ["INV-2026-0005", "paid", "108.00"],
      ["INV-2026-0006", "open", "240.00"],
      ["INV-2026-0007", "void", null],
      ["INV-2026-0008", "open", "240.00"],
    ],
  );
});

test("the register's totals leave void invoices out", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "invoice-register", { ...QUARTER, currency: "GBP" });
  assert.deepEqual(reply.body.totals, [
    { currency: "GBP", rows: 6, values: { invoice_number: null, issued_on: null, customer_name: null, currency: "GBP", status: null, subtotal: "1020.00", tax: "198.00", total: "1218.00" } },
  ]);
});

test("the register can show the memo and the PO number", async () => {
  const { t, harbour } = await seedQuarter();
  await putLayout(t, "invoice-register", harbour, { columns: ["invoice_number", "po_number", "memo"], hidden: ["customer_name", "status", "subtotal", "tax"] });
  const found = await rows(t, "invoice-register", { ...QUARTER, customer: harbour });
  assert.deepEqual(found[0], { invoice_number: "INV-2026-0001", po_number: "PO-77", memo: null, issued_on: "2026-01-05", currency: "GBP", total: "360.00" });
});

test("recurring revenue lists active schedules with a monthly amount", async () => {
  const { t } = await seedQuarter();
  await putLayout(t, "recurring-revenue", "default", { columns: ["schedule_id", "customer_name"] });
  const reply = await report(t, "recurring-revenue");
  assert.deepEqual(
    reply.body.rows.map((row: Record<string, unknown>) => [row.schedule_id, row.customer_name, row.interval, row.per_invoice, row.monthly, row.next_run_on]),
    [
      ["rec_000002", "Atlas Freight", "quarterly", "270.00", "90.00", "2026-04-15"],
      ["rec_000001", "Harbour Coffee", "monthly", "500.00", "500.00", "2026-04-01"],
    ],
  );
  assert.equal(reply.body.totals[0].values.monthly, "590.00");
});

test("paused and ended schedules bring in nothing", async () => {
  const { t } = await seedQuarter();
  await expectOk(post(t, "/v1/recurring/rec_000002/pause"));
  at(t, "2026-01-01");
  const ended = await expectOk(
    call(t, "POST", "/v1/recurring", {
      customer: "cus_000003",
      lines: [{ description: "Bean subscription", quantity: "1", unit_price: "30.00" }],
      interval: "monthly",
      start_on: "2026-01-01",
      end_on: "2026-02-28",
    }),
    201,
  );
  at(t, "2026-03-31");
  const found = await rows(t, "recurring-revenue");
  assert.deepEqual(found.map((row) => row.customer_name), ["Harbour Coffee"]);
  const before = await rows(t, "recurring-revenue", { as_of: "2026-02-01" });
  assert.deepEqual(before.map((row) => row.customer_name), ["Café Lumière", "Harbour Coffee"]);
  assert.equal(ended.body.id, "rec_000003");
});
