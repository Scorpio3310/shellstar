import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openJsonFileStore, parseStoreData } from "../../src/store/json-file-store.ts";
import { createMemoryStore } from "../../src/store/memory-store.ts";

const LAYOUT = {
  id: "lay_000001",
  report: "aged-receivables",
  customer_id: "cus_000001",
  columns: ["due_date", "issued_on"],
  hidden: ["customer_name"],
  created_at: "2026-03-02T09:00:00.000Z",
  updated_at: "2026-03-02T09:00:00.000Z",
};

const SAVED = {
  id: "srp_000001",
  name: "Ageing",
  report: "aged-receivables",
  period: null,
  from: null,
  to: null,
  as_of: null,
  customer_id: null,
  currency: null,
  format: "csv" as const,
  created_at: "2026-03-02T09:00:00.000Z",
  updated_at: "2026-03-02T09:00:00.000Z",
};

test("files from before 4.2 open with no layouts and no saved reports", () => {
  const data = parseStoreData('{"version": 1, "customers": [], "invoices": []}');
  assert.deepEqual(data.column_preferences, []);
  assert.deepEqual(data.saved_reports, []);
});

test("layouts and saved reports are written to the file and read back", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-store-"));
  try {
    const path = join(dir, "ledger.json");
    const store = await openJsonFileStore(path);
    store.columnPreferences.insert(LAYOUT);
    store.savedReports.insert(SAVED);
    await store.save();
    const written = JSON.parse(await readFile(path, "utf8"));
    assert.deepEqual(written.column_preferences, [LAYOUT]);
    assert.deepEqual(written.saved_reports, [SAVED]);
    const reopened = await openJsonFileStore(path);
    assert.deepEqual(reopened.columnPreferences.get("lay_000001"), LAYOUT);
    assert.deepEqual(reopened.savedReports.all(), [SAVED]);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("layouts go in and come out as copies", async () => {
  const store = createMemoryStore();
  store.columnPreferences.insert(LAYOUT);
  const copy = store.columnPreferences.get("lay_000001")!;
  copy.columns.push("amount_due");
  assert.deepEqual(store.columnPreferences.get("lay_000001")!.columns, ["due_date", "issued_on"]);
  store.columnPreferences.update(copy);
  assert.deepEqual(store.data().column_preferences[0].columns, ["due_date", "issued_on", "amount_due"]);
});

const SUBSCRIPTION = {
  id: "rsub_000001",
  saved_report_id: "srp_000001",
  recipients: ["ap@brightside.example"],
  frequency: "weekly" as const,
  weekday: 1,
  month_day: null,
  format: "csv" as const,
  active: true,
  next_run_on: "2026-03-09",
  last_run_on: null,
  created_at: "2026-03-02T09:00:00.000Z",
  updated_at: "2026-03-02T09:00:00.000Z",
};

const DELIVERY = {
  id: "rdl_000001",
  subscription_id: "rsub_000001",
  saved_report_id: "srp_000001",
  report: "aged-receivables",
  to: "ap@brightside.example",
  subject: "Ageing: Aged receivables, As of 9 Mar 2026",
  content_type: "text/csv; charset=utf-8",
  file_name: "aged-receivables-2026-03-09.csv",
  body: "invoice_number,customer_name\r\n",
  created_at: "2026-03-09T07:00:00.000Z",
};

test("files from before subscriptions open with none", () => {
  const data = parseStoreData('{"version": 1, "customers": [], "saved_reports": []}');
  assert.deepEqual(data.report_subscriptions, []);
  assert.deepEqual(data.report_deliveries, []);
});

test("subscriptions and their deliveries are written to the file and read back", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-store-"));
  try {
    const path = join(dir, "ledger.json");
    const store = await openJsonFileStore(path);
    store.savedReports.insert(SAVED);
    store.reportSubscriptions.insert(SUBSCRIPTION);
    store.reportDeliveries.insert(DELIVERY);
    await store.save();
    const reopened = await openJsonFileStore(path);
    assert.deepEqual(reopened.reportSubscriptions.all(), [SUBSCRIPTION]);
    assert.deepEqual(reopened.reportDeliveries.get("rdl_000001"), DELIVERY);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});
