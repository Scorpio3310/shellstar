import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, get, makeApp, post } from "../helpers.ts";

test("a plan change prorates the invoiced period and replaces the lines", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const schedule = (await post(t, "/v1/recurring", { customer: customer.id, interval: "monthly", start_on: "2026-01-15",
    lines: [{ description: "Basic", quantity: "1", unit_price: "300.00" }] })).body;
  await post(t, "/v1/recurring/run?as_of=2026-01-15");
  const reply = await post(t, `/v1/recurring/${schedule.id}/change_plan`, { lines: [{ description: "Plus", quantity: "1", unit_price: "500.00" }], effective_on: "2026-02-01" });
  assert.equal(reply.status, 200, reply.text);
  assert.deepEqual(reply.body.period, { start_on: "2026-01-15", end_on: "2026-02-14", days: 31, days_left: 14 });
  assert.equal(reply.body.invoice.total, "90.33");
  assert.equal((await get(t, `/v1/recurring/${schedule.id}`)).body.lines[0].description, "Plus");
});
