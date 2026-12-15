import { test } from "node:test";
import assert from "node:assert/strict";
import { CURRENT_VERSION, MigrationError, migrate } from "../../src/store/migrations.ts";
import { parseStoreData } from "../../src/store/json-file-store.ts";

const version0 = () => ({
  customers: [{ id: "cus_1", name: "Ada", email: "ada@example.com", currency: "USD", terms_days: 14 }],
  invoices: [{ id: "inv_1", customer_id: "cus_1", lines: [{ id: "li_1", description: "x", quantity: "1", unit_price: "5", tax_rate: null }] }],
  counters: { "invoice:2025": 12 },
});

test("brings a 3.x file up to date", () => {
  const data = migrate(version0());
  assert.equal(data.version, CURRENT_VERSION);
  const [customer] = data.customers as Record<string, unknown>[];
  assert.equal(customer.payment_terms_days, 14);
  assert.equal("terms_days" in customer, false);
  assert.equal(customer.archived_at, null);
  const [invoice] = data.invoices as { lines: Record<string, unknown>[]; marked_uncollectible_at: unknown }[];
  assert.deepEqual(invoice.lines[0], { id: "li_1", description: "x", quantity: "1", unit_price: "5", tax_rate_id: null });
  assert.equal(invoice.marked_uncollectible_at, null);
  assert.deepEqual(data.sequences, { "invoice:2025": 12 });
});

test("leaves a current file as it is", () => {
  const data = { version: 1, customers: [], sequences: { a: 1 } };
  assert.deepEqual(migrate(structuredClone(data)), data);
});

test("refuses files from newer releases and nonsense versions", () => {
  assert.throws(() => migrate({ version: 2 }), (error: unknown) => error instanceof MigrationError && /newer release/.test(error.message));
  assert.throws(() => migrate({ version: "one" }), MigrationError);
  assert.throws(() => migrate({ version: 0, customers: {} }), /"customers" must be a list/);
});

test("the store reads old files through the migrations", () => {
  const data = parseStoreData(JSON.stringify(version0()), "old.json");
  assert.equal(data.customers[0].payment_terms_days, 14);
  assert.equal(data.sequences["invoice:2025"], 12);
  assert.throws(() => parseStoreData("[]", "x.json"), /x\.json: not a ledger data file/);
});
