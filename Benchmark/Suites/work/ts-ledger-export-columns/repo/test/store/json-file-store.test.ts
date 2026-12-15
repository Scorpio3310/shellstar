import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openJsonFileStore, parseStoreData } from "../../src/store/json-file-store.ts";

async function folder() {
  return mkdtemp(join(tmpdir(), "ledger-store-"));
}

test("a missing file is an empty store, written on the first save", async () => {
  const dir = await folder();
  try {
    const path = join(dir, "nested", "ledger.json");
    const store = await openJsonFileStore(path);
    assert.equal(store.customers.count(), 0);
    store.sequences.next("invoice:2026");
    await store.save();
    const saved = JSON.parse(await readFile(path, "utf8"));
    assert.equal(saved.version, 1);
    assert.deepEqual(saved.sequences, { "invoice:2026": 1 });
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("what was saved comes back on open", async () => {
  const dir = await folder();
  try {
    const path = join(dir, "ledger.json");
    const store = await openJsonFileStore(path);
    store.taxRates.insert({ id: "txr_1", name: "VAT", percent: "20", country: "GB", active: true, created_at: "2026-01-01T00:00:00.000Z" });
    await store.save();
    const again = await openJsonFileStore(path);
    assert.equal(again.taxRates.get("txr_1")?.percent, "20");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("saves leave no temporary files, and an unchanged store writes nothing", async () => {
  const dir = await folder();
  try {
    const path = join(dir, "ledger.json");
    const store = await openJsonFileStore(path);
    await store.save();
    assert.deepEqual(await readdir(dir), []);
    store.sequences.next("x");
    await store.save();
    assert.deepEqual(await readdir(dir), ["ledger.json"]);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("refuses a file of another version or that is not JSON", async () => {
  assert.throws(() => parseStoreData('{"version": 2}', "x.json"), /unknown store version 2/);
  const dir = await folder();
  try {
    const path = join(dir, "ledger.json");
    await writeFile(path, "{not json", "utf8");
    await assert.rejects(openJsonFileStore(path), SyntaxError);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("older files without the newer collections still open", () => {
  const data = parseStoreData('{"version": 1, "customers": [], "invoices": []}');
  assert.deepEqual(data.events, []);
  assert.deepEqual(data.recurring, []);
});
