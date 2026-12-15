import { test } from "node:test";
import assert from "node:assert/strict";
import { expectOk, patch } from "../../helpers.ts";
import { report, seedQuarter } from "../fixtures.ts";

test("an HTML report is a table with a header, rows and a totals footer", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "customer-balances", { format: "html", currency: "GBP" });
  assert.equal(reply.headers["content-type"], "text/html; charset=utf-8");
  assert.match(reply.text, /^<section class="report" data-report="customer-balances">\n<h2>Customer balances<\/h2>\n<p class="report-run">As of 31 Mar 2026, in GBP<\/p>/);
  assert.match(reply.text, /<thead><tr><th>Customer ID<\/th><th>Customer<\/th><th>Currency<\/th><th class="num">Open invoices<\/th>/);
  assert.match(reply.text, /<tr><td>cus_000001<\/td><td>Harbour Coffee<\/td><td>GBP<\/td><td class="num">3<\/td><td class="num">580\.00<\/td>/);
  assert.match(reply.text, /<tfoot>\n<tr><th>Total<\/th><th><\/th><th>GBP<\/th><th class="num">4<\/th><th class="num">980\.00<\/th>/);
});

test("escapes what customers typed", async () => {
  const { t, harbour } = await seedQuarter();
  await expectOk(patch(t, `/v1/customers/${harbour}`, { name: "Harbour <Coffee> & Co" }));
  const reply = await report(t, "customer-balances", { format: "html", customer: harbour });
  assert.match(reply.text, /<td>Harbour &lt;Coffee&gt; &amp; Co<\/td>/);
});

test("an empty report says so and has no footer", async () => {
  const { t } = await seedQuarter();
  const reply = await report(t, "credit-notes", { format: "html", from: "2026-01-01", to: "2026-01-31" });
  assert.match(reply.text, /<tr><td colspan="7">Nothing to report\.<\/td><\/tr>/);
  assert.doesNotMatch(reply.text, /<tfoot>/);
});
