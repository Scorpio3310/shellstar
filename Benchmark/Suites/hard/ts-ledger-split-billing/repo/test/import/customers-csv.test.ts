import { test } from "node:test";
import assert from "node:assert/strict";
import { importCustomers } from "../../src/import/customers-csv.ts";
import { CustomerService } from "../../src/customers/service.ts";
import { createMemoryStore } from "../../src/store/memory-store.ts";
import { fixedClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { testConfig } from "../helpers.ts";

function service() {
  const store = createMemoryStore();
  return { store, customers: new CustomerService({ store, clock: fixedClock("2026-03-02T09:00:00.000Z"), ids: sequentialIds(), config: testConfig() }) };
}

test("imports every row of a good file", () => {
  const { customers, store } = service();
  const csv = "name,email,currency,payment_terms_days,tax_exempt\nHarbour Coffee,ap@harbour.example,GBP,14,no\nNorthwind,ap@northwind.example,usd,,yes\n";
  const report = importCustomers(customers, csv);
  assert.deepEqual(report, { rows: 2, created: 2, skipped: 0, problems: [] });
  const imported = store.customers.all();
  assert.deepEqual(imported.map((c) => [c.name, c.currency, c.payment_terms_days, c.tax_exempt]), [
    ["Harbour Coffee", "GBP", 14, false],
    ["Northwind", "USD", 30, true],
  ]);
});

test("imports nothing when any row is bad, and says which lines", () => {
  const { customers, store } = service();
  const csv = "name,email,currency\nGood,good@example.com,EUR\nBad,not-an-email,EUR\nAlso bad,bad@example.com,XYZ\n";
  const report = importCustomers(customers, csv);
  assert.equal(report.created, 0);
  assert.deepEqual(report.problems.map((p) => p.line), [3, 4]);
  assert.match(report.problems[0].message, /email/);
  assert.equal(store.customers.count(), 0);
});

test("checks the header", () => {
  const { customers } = service();
  assert.deepEqual(importCustomers(customers, "name,mail,currency\n").problems.map((p) => p.message), ["Unknown column: mail", "Missing column: email"]);
  assert.deepEqual(importCustomers(customers, "").problems, [{ line: 1, message: "The file is empty" }]);
});

test("skips customers that exist, and catches duplicates within the file", () => {
  const { customers } = service();
  customers.create({ name: "Existing", email: "old@example.com", currency: "USD" });
  assert.deepEqual(importCustomers(customers, "name,email,currency\nOld,OLD@example.com,USD\nNew,new@example.com,USD\n"), {
    rows: 2,
    created: 1,
    skipped: 1,
    problems: [],
  });
  const twice = importCustomers(customers, "name,email,currency\nA,dup@example.com,USD\nB,dup@example.com,USD\n");
  assert.deepEqual(twice.problems.map((p) => p.line), [3]);
});

test("a dry run checks without creating", () => {
  const { customers, store } = service();
  const report = importCustomers(customers, "name,email,currency\nA,a@example.com,USD\n", { dryRun: true });
  assert.deepEqual(report, { rows: 1, created: 0, skipped: 0, problems: [] });
  assert.equal(store.customers.count(), 0);
});
