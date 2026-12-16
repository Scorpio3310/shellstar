import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runCli } from "../../src/cli/run.ts";
import type { Io } from "../../src/cli/io.ts";
import { createMemoryStore } from "../../src/store/memory-store.ts";
import type { MemoryStore } from "../../src/store/memory-store.ts";
import { manualClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { createServices } from "../../src/services.ts";
import { testConfig } from "../helpers.ts";

function io(env: Record<string, string> = {}) {
  const out: string[] = [];
  const err: string[] = [];
  const value: Io = { out: (text) => out.push(text), err: (text) => err.push(text), env };
  return { io: value, out: () => out.join(""), err: () => err.join("") };
}

const clock = () => manualClock("2026-03-02T09:00:00.000Z");

function seeded(ids = sequentialIds()): MemoryStore {
  const store = createMemoryStore();
  const services = createServices({ store, clock: clock(), ids, config: testConfig() });
  const customer = services.customers.create({ name: "Harbour Coffee", email: "ap@harbour.example", currency: "GBP", locale: "en-GB", payment_terms_days: 14 });
  const invoice = services.invoices.create({ customer_id: customer.id, lines: [{ description: "Espresso machine service", quantity: "1", unit_price: "180.00", tax_rate_id: null }], memo: null, po_number: null });
  services.invoices.finalize(invoice.id);
  services.invoices.create({ customer_id: customer.id, lines: [], memo: null, po_number: null });
  return store;
}

test("without a command it prints the usage and fails", async () => {
  const run = io();
  assert.equal(await runCli([], run.io), 2);
  assert.match(run.out(), /^usage: ledger <command>/);
  assert.equal(await runCli(["--help"], io().io), 0);
});

test("an unknown command or option is a usage error", async () => {
  const run = io();
  assert.equal(await runCli(["frobnicate"], run.io), 2);
  assert.equal(run.err(), "ledger: Unknown command: frobnicate\n");
  const option = io();
  assert.equal(await runCli(["export", "--fast"], option.io), 2);
  assert.match(option.err(), /Unknown option '--fast'/);
});

test("exports invoices as CSV to standard output", async () => {
  const run = io();
  assert.equal(await runCli(["export", "invoices"], run.io, { store: seeded(), clock: clock(), ids: sequentialIds() }), 0);
  const lines = run.out().split("\r\n");
  assert.equal(lines[0].split(",")[0], "number");
  assert.match(lines[1], /^INV-2026-0001,open,cus_000001,Harbour Coffee,GBP,2026-03-02,2026-03-16,180\.00,0\.00,180\.00,0\.00,0\.00,180\.00,$/);
  assert.equal(lines.length, 3);
});

test("writes the export to a file when asked", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-cli-"));
  try {
    const run = io();
    const out = join(dir, "payments.csv");
    assert.equal(await runCli(["export", "payments", "--out", out], run.io, { store: seeded() }), 0);
    assert.equal(await readFile(out, "utf8"), "payment_id,received_on,invoice_number,customer_name,currency,amount,method,reference\r\n");
    assert.equal(run.err(), `Wrote ${out}\n`);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("checks the export's dates", async () => {
  const run = io();
  assert.equal(await runCli(["export", "invoices", "--from", "2026-02-30"], run.io, { store: seeded() }), 2);
  assert.equal(run.err(), "ledger: --from must be a date, YYYY-MM-DD\n");
});

test("lists invoices as a table", async () => {
  const run = io();
  assert.equal(await runCli(["invoices", "list"], run.io, { store: seeded() }), 0);
  const lines = run.out().split("\n");
  assert.match(lines[0], /^number +status +customer +issued +cur +total +due$/);
  assert.match(lines[2], /^\(draft\) +draft +cus_000001 +GBP +0\.00 +0\.00$/);
  assert.match(lines[3], /^INV-2026-0001 +open +cus_000001 +2026-03-02 +GBP +180\.00 +180\.00$/);
});

test("shows an invoice by its number", async () => {
  const run = io();
  assert.equal(await runCli(["invoices", "show", "INV-2026-0001"], run.io, { store: seeded() }), 0);
  assert.match(run.out(), /Amount due +£180\.00$/m);
  const missing = io();
  assert.equal(await runCli(["invoices", "show", "INV-1999-0001"], missing.io, { store: seeded() }), 2);
});

test("lists reminders as of a date", async () => {
  const run = io();
  assert.equal(await runCli(["reminders", "--as-of", "2026-04-01"], run.io, { store: seeded() }), 0);
  assert.match(run.out(), /^INV-2026-0001 +Harbour Coffee +16 +firm +£180\.00$/m);
  const none = io();
  await runCli(["reminders", "--as-of", "2026-03-10"], none.io, { store: seeded() });
  assert.equal(none.out(), "Nothing overdue on 2026-03-10.\n");
});

test("imports customers from a file, all or none", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-cli-"));
  try {
    const good = join(dir, "good.csv");
    const bad = join(dir, "bad.csv");
    await writeFile(good, "name,email,currency\nA,a@example.com,USD\nB,b@example.com,EUR\n");
    await writeFile(bad, "name,email,currency\nA,a@example.com,USD\nB,oops,EUR\n");
    const store = createMemoryStore();
    const failed = io();
    assert.equal(await runCli(["import", "customers", bad], failed.io, { store }), 1);
    assert.equal(failed.err(), `${bad}:3: email is not an email address\nNothing imported: 1 problem.\n`);
    const dry = io();
    assert.equal(await runCli(["import", "customers", good, "--dry-run"], dry.io, { store }), 0);
    assert.equal(dry.out(), "2 rows checked; nothing imported (--dry-run).\n");
    assert.equal(store.customers.count(), 0);
    const done = io();
    assert.equal(await runCli(["import", "customers", good], done.io, { store }), 0);
    assert.equal(done.out(), "Imported 2 customers.\n");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("seed needs a data file", async () => {
  const run = io();
  assert.equal(await runCli(["seed"], run.io), 2);
  assert.match(run.err(), /seed writes to the data file/);
});

test("seeds an empty data file once", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-cli-"));
  try {
    const env = { LEDGER_DATA_FILE: join(dir, "ledger.json") };
    const run = io(env);
    assert.equal(await runCli(["seed"], run.io), 0);
    const data = JSON.parse(await readFile(env.LEDGER_DATA_FILE, "utf8"));
    assert.equal(data.customers.length, 2);
    assert.equal(data.invoices.length, 2);
    assert.equal(data.payments.length, 1);
    const again = io(env);
    assert.equal(await runCli(["seed"], again.io), 2);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("sends the webhook deliveries that are due", async () => {
  const store = createMemoryStore();
  const services = createServices({ store, clock: clock(), ids: sequentialIds(), config: testConfig() });
  services.webhooks.create({ url: "https://hooks.example/ledger", description: null, events: [] });
  services.customers.create({ name: "Ada", email: "ada@example.com", currency: "USD" });
  const bodies: string[] = [];
  const run = io();
  const code = await runCli(["webhooks", "deliver"], run.io, {
    store,
    clock: clock(),
    send: async (request) => {
      bodies.push(request.body);
      return { status: 200, headers: {} };
    },
  });
  assert.equal(code, 0);
  assert.equal(run.out(), "1 delivery attempted: 1 succeeded, 0 to retry, 0 failed.\n");
  assert.equal(JSON.parse(bodies[0]).type, "customer.created");
  const list = io();
  await runCli(["webhooks", "list"], list.io, { store });
  assert.match(list.out(), /^we_000001 +active +all +0 +https:\/\/hooks\.example\/ledger$/m);
});

test("queues reminder emails", async () => {
  const ids = sequentialIds();
  const store = seeded(ids);
  const run = io();
  assert.equal(await runCli(["reminders", "--as-of", "2026-04-01", "--send"], run.io, { store, clock: clock(), ids }), 0);
  assert.match(run.out(), /^msg_000001 {2}firm {4}INV-2026-0001 {2}ap@harbour\.example$/m);
  assert.match(run.out(), /1 reminder put in the outbox\.\n$/);
  assert.equal(store.outbox.count(), 1);
});
