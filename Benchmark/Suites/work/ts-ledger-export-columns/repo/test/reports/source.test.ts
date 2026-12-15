import { test } from "node:test";
import assert from "node:assert/strict";
import { toDecimalString } from "../../src/money/money.ts";
import { InvoiceService } from "../../src/invoices/service.ts";
import { ReportSource, byName } from "../../src/reports/source.ts";
import type { ReportParams } from "../../src/reports/report.ts";
import { sequentialIds } from "../../src/util/ids.ts";
import { seedQuarter } from "./fixtures.ts";

async function source() {
  const quarter = await seedQuarter();
  const { t } = quarter;
  const invoices = new InvoiceService({ store: t.store, clock: t.clock, ids: sequentialIds(), config: t.config });
  return { ...quarter, source: new ReportSource(t.store, invoices) };
}

function params(fields: Partial<ReportParams>): ReportParams {
  return { asOf: "2026-03-31", from: null, to: null, customerId: null, currency: null, ...fields };
}

const amounts = (found: { total: unknown; paid: unknown; credited: unknown; due: unknown }) =>
  [found.total, found.paid, found.credited, found.due].map((value) => toDecimalString(value as never));

test("an invoice's amounts at the end of a day count what was paid and credited by then", async () => {
  const { source: s, invoices } = await source();
  assert.deepEqual(amounts(s.amountsOn(invoices["INV-2026-0003"], "2026-03-25")), ["480.00", "0.00", "0.00", "480.00"]);
  assert.deepEqual(amounts(s.amountsOn(invoices["INV-2026-0003"], "2026-03-26")), ["480.00", "80.00", "0.00", "400.00"]);
  assert.deepEqual(amounts(s.amountsOn(invoices["INV-2026-0006"], "2026-03-02")), ["240.00", "0.00", "0.00", "240.00"]);
  assert.deepEqual(amounts(s.amountsOn(invoices["INV-2026-0006"], "2026-03-03")), ["240.00", "0.00", "40.00", "200.00"]);
});

test("receivables are what was owed at the end of the day, whatever happened since", async () => {
  const { source: s } = await source();
  const numbers = (found: { number: string | null }[]) => found.map((invoice) => invoice.number);
  assert.deepEqual(numbers(s.receivables(params({ asOf: "2026-03-02" }))), ["INV-2026-0001", "INV-2026-0002", "INV-2026-0003", "INV-2026-0004", "INV-2026-0006"]);
  assert.deepEqual(numbers(s.receivables(params({}))), ["INV-2026-0001", "INV-2026-0002", "INV-2026-0003", "INV-2026-0004", "INV-2026-0006", "INV-2026-0008"]);
  assert.deepEqual(numbers(s.receivables(params({ currency: "EUR" }))), ["INV-2026-0002", "INV-2026-0008"]);
  assert.deepEqual(numbers(s.receivables(params({ asOf: "2026-01-04" }))), []);
});

test("a void invoice was owed until the day it was voided", async () => {
  const { source: s, invoices } = await source();
  const voided = s.invoice(invoices["INV-2026-0007"]);
  assert.equal(voided.status, "void");
  assert.equal(s.receivables(params({ asOf: "2026-03-04" })).some((invoice) => invoice.id === voided.id), false);
  assert.equal(s.receivables(params({ asOf: "2026-03-05" })).some((invoice) => invoice.id === voided.id), false);
});

test("written off counts from the day it was marked", async () => {
  const { source: s, invoices } = await source();
  const written = s.invoice(invoices["INV-2026-0002"]);
  assert.equal(s.writtenOffBy(written, "2026-03-24"), false);
  assert.equal(s.writtenOffBy(written, "2026-03-25"), true);
  assert.equal(s.writtenOffBy(s.invoice(invoices["INV-2026-0001"]), "2026-03-31"), false);
});

test("invoices issued in a period leave out void ones and keep to the filters", async () => {
  const { source: s, harbour } = await source();
  const numbers = (found: { number: string | null }[]) => found.map((invoice) => invoice.number);
  assert.deepEqual(numbers(s.invoicesIssuedIn(params({ from: "2026-03-01", to: "2026-03-31" }))), ["INV-2026-0006", "INV-2026-0008"]);
  assert.deepEqual(numbers(s.invoicesIssuedIn(params({ from: "2026-01-01", to: "2026-03-31", customerId: harbour }))), ["INV-2026-0001", "INV-2026-0004", "INV-2026-0006"]);
});

test("payments and credit notes in a period, oldest first", async () => {
  const { source: s, atlas } = await source();
  assert.deepEqual(
    s.paymentsReceivedIn(params({ from: "2026-02-01", to: "2026-03-31", customerId: atlas })).map((payment) => payment.received_on),
    ["2026-02-20", "2026-03-26"],
  );
  assert.deepEqual(
    s.creditNotesIssuedIn(params({ from: "2026-03-01", to: "2026-03-31" })).map((note) => note.reason),
    ["Short delivery"],
  );
});

test("a customer's last payment on or before a date", async () => {
  const { source: s, harbour, atlas, lumiere } = await source();
  assert.equal(s.lastPaymentOn(atlas, "2026-03-31"), "2026-03-26");
  assert.equal(s.lastPaymentOn(atlas, "2026-03-25"), "2026-02-20");
  assert.equal(s.lastPaymentOn(harbour, "2026-02-09"), null);
  assert.equal(s.lastPaymentOn(lumiere, "2026-03-31"), null);
});

test("the same customer is looked up once per run", async () => {
  const { source: s, t, harbour } = await source();
  const first = s.customer(harbour);
  t.store.customers.update({ ...first, name: "Harbour Coffee Roasters" });
  assert.equal(s.customer(harbour).name, "Harbour Coffee");
  assert.throws(() => s.customer("cus_999999"), /no customer cus_999999/);
});

test("names sort as people sort them", () => {
  assert.deepEqual(["harbour", "Atlas", "café", "Bramble"].sort(byName), ["Atlas", "Bramble", "café", "harbour"]);
  assert.deepEqual(["b", "B", "a"].sort(byName), ["a", "B", "b"]);
});
