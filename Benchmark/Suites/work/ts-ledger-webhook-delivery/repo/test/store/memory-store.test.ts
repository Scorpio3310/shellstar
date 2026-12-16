import { test } from "node:test";
import assert from "node:assert/strict";
import { createMemoryStore } from "../../src/store/memory-store.ts";
import type { TaxRate } from "../../src/tax/tax-rate.ts";

const rate = (id: string, name = "VAT"): TaxRate => ({ id, name, percent: "20", country: null, active: true, created_at: "2026-01-01T00:00:00.000Z" });

test("keeps records by id, in the order inserted", () => {
  const store = createMemoryStore();
  store.taxRates.insert(rate("txr_b"));
  store.taxRates.insert(rate("txr_a"));
  assert.deepEqual(store.taxRates.all().map((r) => r.id), ["txr_b", "txr_a"]);
  assert.equal(store.taxRates.get("txr_a")?.id, "txr_a");
  assert.equal(store.taxRates.get("txr_c"), undefined);
  assert.equal(store.taxRates.count(), 2);
});

test("hands out copies, so changes need an update", () => {
  const store = createMemoryStore();
  store.taxRates.insert(rate("txr_a"));
  const copy = store.taxRates.get("txr_a")!;
  copy.name = "Changed";
  assert.equal(store.taxRates.get("txr_a")!.name, "VAT");
  store.taxRates.update(copy);
  assert.equal(store.taxRates.get("txr_a")!.name, "Changed");
});

test("refuses duplicate inserts and updates of missing records", () => {
  const store = createMemoryStore();
  store.taxRates.insert(rate("txr_a"));
  assert.throws(() => store.taxRates.insert(rate("txr_a")), /exists already/);
  assert.throws(() => store.taxRates.update(rate("txr_z")), /no txr_z/);
});

test("deletes", () => {
  const store = createMemoryStore();
  store.taxRates.insert(rate("txr_a"));
  assert.equal(store.taxRates.delete("txr_a"), true);
  assert.equal(store.taxRates.delete("txr_a"), false);
  assert.equal(store.taxRates.count(), 0);
});

test("sequences count on their own", () => {
  const store = createMemoryStore();
  assert.equal(store.sequences.peek("invoice:2026"), 0);
  assert.equal(store.sequences.next("invoice:2026"), 1);
  assert.equal(store.sequences.next("invoice:2026"), 2);
  assert.equal(store.sequences.next("invoice:2027"), 1);
  assert.equal(store.sequences.peek("invoice:2026"), 2);
});

test("gives back its data in the file layout", () => {
  const store = createMemoryStore();
  store.taxRates.insert(rate("txr_a"));
  store.sequences.next("invoice:2026");
  const data = store.data();
  assert.equal(data.version, 1);
  assert.deepEqual(data.tax_rates.map((r) => r.id), ["txr_a"]);
  assert.deepEqual(data.sequences, { "invoice:2026": 1 });
  assert.deepEqual(data.invoices, []);
});
