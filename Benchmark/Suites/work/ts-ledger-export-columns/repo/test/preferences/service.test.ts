import { test } from "node:test";
import assert from "node:assert/strict";
import { createServices } from "../../src/services.ts";
import { createMemoryStore } from "../../src/store/memory-store.ts";
import { manualClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { NotFoundError } from "../../src/util/errors.ts";
import { agedReceivables } from "../../src/reports/definitions/aged-receivables.ts";
import { layoutIds } from "../../src/reports/columns/layout.ts";
import { testConfig } from "../helpers.ts";

function setup() {
  const clock = manualClock("2026-03-02T09:00:00.000Z");
  const store = createMemoryStore();
  const services = createServices({ store, clock, ids: sequentialIds(), config: testConfig() });
  const customer = services.customers.create({ name: "Harbour Coffee", email: "ap@harbour.example", currency: "GBP", locale: "en-GB", payment_terms_days: 14 });
  return { clock, store, services, customer };
}

test("saves one layout per report and scope, replacing the last", () => {
  const { clock, store, services } = setup();
  const first = services.preferences.save(agedReceivables, { kind: "account" }, { columns: ["due_date"], hidden: [] });
  clock.advance(60_000);
  const second = services.preferences.save(agedReceivables, { kind: "account" }, { columns: [], hidden: ["customer_name"] });
  assert.equal(second.id, first.id);
  assert.equal(second.created_at, "2026-03-02T09:00:00.000Z");
  assert.equal(second.updated_at, "2026-03-02T09:01:00.000Z");
  assert.deepEqual([second.columns, second.hidden], [[], ["customer_name"]]);
  assert.equal(store.columnPreferences.count(), 1);
});

test("a customer's layout needs the customer", () => {
  const { services } = setup();
  assert.throws(() => services.preferences.save(agedReceivables, { kind: "customer", customerId: "cus_999999" }, { columns: [], hidden: [] }), NotFoundError);
});

test("a run for a customer uses their layout, then the account's, then the report's", () => {
  const { services, customer } = setup();
  const run = (customerId: string | null) => services.reports.layoutFor(agedReceivables, customerId);
  assert.equal(run(customer.id).source, "report");
  services.preferences.save(agedReceivables, { kind: "account" }, { columns: ["amount_due"], hidden: [] });
  assert.equal(run(customer.id).source, "account");
  assert.equal(run(null).source, "account");
  services.preferences.save(agedReceivables, { kind: "customer", customerId: customer.id }, { columns: ["due_date", "issued_on"], hidden: [] });
  assert.equal(run(customer.id).source, "customer");
  assert.deepEqual(layoutIds(run(customer.id)).slice(0, 3), ["due_date", "issued_on", "invoice_number"]);
  assert.equal(run(null).source, "account");
});

test("resetting a layout falls back, and resetting nothing says so", () => {
  const { services, customer } = setup();
  const scope = { kind: "customer", customerId: customer.id } as const;
  services.preferences.save(agedReceivables, scope, { columns: ["amount_due"], hidden: [] });
  assert.equal(services.preferences.reset(agedReceivables, scope), true);
  assert.equal(services.preferences.get(agedReceivables, scope), null);
  assert.equal(services.preferences.reset(agedReceivables, scope), false);
});

test("lists a report's layouts, the account's first", () => {
  const { services, customer } = setup();
  services.preferences.save(agedReceivables, { kind: "customer", customerId: customer.id }, { columns: ["amount_due"], hidden: [] });
  services.preferences.save(agedReceivables, { kind: "account" }, { columns: [], hidden: ["currency"] });
  assert.deepEqual(services.preferences.repo.forReport("aged-receivables").map((layout) => layout.customer_id), [null, customer.id]);
  assert.equal(services.preferences.repo.forCustomer(customer.id).length, 1);
});
