import { test } from "node:test";
import assert from "node:assert/strict";
import { expectOk, get } from "../helpers.ts";
import { seedQuarter } from "../reports/fixtures.ts";

test("the dashboard has each currency's figures", async () => {
  const { t, harbour, atlas, lumiere } = await seedQuarter();
  const body = (await expectOk(get(t, "/v1/dashboard"))).body;
  assert.equal(body.object, "dashboard");
  assert.equal(body.as_of, "2026-03-31");
  assert.deepEqual(body.currencies, [
    {
      currency: "EUR",
      receivables: "360.00",
      overdue: "120.00",
      open_invoices: 2,
      dso: "90.0",
      invoiced_this_month: "240.00",
      invoiced_last_month: "0.00",
      collected_this_month: "0.00",
      top_customers: [{ customer: lumiere, name: "Café Lumière", total: "360.00" }],
    },
    {
      currency: "GBP",
      receivables: "980.00",
      overdue: "980.00",
      open_invoices: 4,
      dso: "72.4",
      invoiced_this_month: "240.00",
      invoiced_last_month: "618.00",
      collected_this_month: "80.00",
      top_customers: [
        { customer: harbour, name: "Harbour Coffee", total: "630.00" },
        { customer: atlas, name: "Atlas Freight", total: "588.00" },
      ],
    },
  ]);
});

test("the dashboard on an earlier date, in one currency", async () => {
  const { t } = await seedQuarter();
  const body = (await expectOk(get(t, "/v1/dashboard?as_of=2026-02-28&currency=gbp"))).body;
  assert.equal(body.currencies.length, 1);
  const gbp = body.currencies[0];
  assert.equal(gbp.currency, "GBP");
  assert.equal(gbp.receivables, "860.00");
  assert.equal(gbp.invoiced_this_month, "618.00");
  assert.equal(gbp.invoiced_last_month, "360.00");
  assert.equal(gbp.collected_this_month, "118.00");
  assert.equal(gbp.dso, "79.1");
});

test("the dashboard refuses a currency it does not know and a date that is not one", async () => {
  const { t } = await seedQuarter();
  assert.equal((await get(t, "/v1/dashboard?currency=XYZ")).status, 400);
  assert.equal((await get(t, "/v1/dashboard?as_of=31-03-2026")).status, 400);
});
