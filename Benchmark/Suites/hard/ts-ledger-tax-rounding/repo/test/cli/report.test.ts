import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runCli } from "../../src/cli/run.ts";
import type { Io } from "../../src/cli/io.ts";
import { manualClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { seedQuarter } from "../reports/fixtures.ts";

function io() {
  const out: string[] = [];
  const err: string[] = [];
  const value: Io = { out: (text) => out.push(text), err: (text) => err.push(text), env: {} };
  return { io: value, out: () => out.join(""), err: () => err.join("") };
}

async function cli(argv: string[]) {
  const { t } = await seedQuarter();
  const run = io();
  const code = await runCli(argv, run.io, { store: t.store, clock: manualClock("2026-03-31T09:00:00.000Z"), ids: sequentialIds() });
  return { code, out: run.out(), err: run.err(), t };
}

test("lists the reports", async () => {
  const { code, out } = await cli(["report", "list"]);
  assert.equal(code, 0);
  assert.match(out, /^report +title +takes$/m);
  assert.match(out, /^aged-receivables +Aged receivables +as_of, customer, currency$/m);
  assert.match(out, /^sales-by-customer +Sales by customer +period, customer, currency$/m);
});

test("lists a report's columns", async () => {
  const { code, out } = await cli(["report", "columns", "aged-receivables"]);
  assert.equal(code, 0);
  assert.match(out, /^due_date +Due +date +default$/m);
  assert.match(out, /^po_number +PO number +text +optional$/m);
});

test("runs a report as a text table by default", async () => {
  const { code, out } = await cli(["report", "customer-balances", "--currency", "GBP"]);
  assert.equal(code, 0);
  assert.match(out, /^Customer balances\nAs of 31 Mar 2026, in GBP\n/);
  assert.match(out, /^cus_000001 +Harbour Coffee +GBP +3 +580\.00 +580\.00 +2026-02-10$/m);
});

test("writes CSV to a file", async () => {
  const dir = await mkdtemp(join(tmpdir(), "ledger-report-"));
  try {
    const file = join(dir, "ageing.csv");
    const { code, err } = await cli(["report", "aged-receivables", "--as-of", "2026-03-31", "--format", "csv", "--out", file]);
    assert.equal(code, 0);
    assert.equal(err, `Wrote ${file}\n`);
    const lines = (await readFile(file, "utf8")).split("\r\n");
    assert.equal(lines[0].split(",")[3], "issued_on");
    assert.equal(lines[1], "INV-2026-0003,Atlas Freight,GBP,2026-02-10,2026-03-12,19,0.00,400.00,0.00,0.00,0.00,400.00");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("sets, shows and resets a customer's layout", async () => {
  const { t } = await seedQuarter();
  const options = { store: t.store, clock: manualClock("2026-03-31T09:00:00.000Z"), ids: sequentialIds() };
  const set = io();
  assert.equal(await runCli(["report", "layout", "aged-receivables", "--customer", "cus_000001", "--columns", "invoice_number,amount_due", "--hidden", "current,days_1_30,days_31_60,days_61_90,days_over_90"], set.io, options), 0);
  assert.equal(set.out(), "aged-receivables (customer layout): invoice_number, amount_due, customer_name, currency, issued_on, due_date, days_overdue\n");
  const show = io();
  assert.equal(await runCli(["report", "layout", "aged-receivables", "--customer", "cus_000002"], show.io, options), 0);
  assert.match(show.out(), /^aged-receivables \(report layout\): invoice_number, customer_name,/);
  const reset = io();
  assert.equal(await runCli(["report", "layout", "aged-receivables", "--customer", "cus_000001", "--reset"], reset.io, options), 0);
  assert.equal(reset.err(), "Removed the cus_000001 layout of aged-receivables.\n");
  assert.equal(t.store.columnPreferences.count(), 0);
});

test("lists and runs saved reports", async () => {
  const { t } = await seedQuarter();
  t.app.services.savedReports.create({ name: "Q1 tax", report: "tax-summary", period: null, from: "2026-01-01", to: "2026-03-31", as_of: null, customer_id: null, currency: "GBP", format: "csv" });
  const options = { store: t.store, clock: manualClock("2026-03-31T09:00:00.000Z"), ids: sequentialIds() };
  const list = io();
  assert.equal(await runCli(["report", "saved"], list.io, options), 0);
  assert.match(list.out(), /^srp_000001 +Q1 tax +tax-summary +2026-01-01\.\.2026-03-31 +csv$/m);
  const run = io();
  assert.equal(await runCli(["report", "saved", "srp_000001"], run.io, options), 0);
  assert.equal(run.out(), "tax_rate_name,percent,currency,taxable,tax\r\nVAT 20%,20,GBP,990.00,198.00\r\n(no tax),0,GBP,30.00,0.00\r\n");
});

test("usage mistakes exit 2, report mistakes 1", async () => {
  assert.equal((await cli(["report"])).code, 2);
  assert.equal((await cli(["report", "aged-receivables", "--format", "xlsx"])).code, 2);
  assert.equal((await cli(["report", "aged-receivables", "--delimiter", "pipe", "--format", "csv"])).code, 2);
  const unknown = await cli(["report", "profit-and-loss"]);
  assert.equal(unknown.code, 1);
  assert.equal(unknown.err, "ledger: No such report: profit-and-loss\n");
  const wrong = await cli(["report", "aged-receivables", "--from", "2026-01-01", "--to", "2026-01-31"]);
  assert.equal(wrong.code, 1);
  assert.equal(wrong.err, "ledger: aged-receivables does not take from\n");
});
