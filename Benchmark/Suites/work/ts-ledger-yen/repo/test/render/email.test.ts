import { test } from "node:test";
import assert from "node:assert/strict";
import { composeInvoiceEmail } from "../../src/render/email.ts";
import type { InvoiceView } from "../../src/render/view.ts";

const view: InvoiceView = {
  title: "INVOICE",
  number: "INV-2026-0007",
  status: "open",
  issued: "2 Mar 2026",
  due: "1 Apr 2026",
  terms: "Net 30",
  poNumber: null,
  memo: null,
  company: { name: "Brightside Studio", email: "billing@brightside.example", address: [], tax_id: null },
  billTo: ["Ada & Co", "ada@example.com"],
  lines: [{ description: "Logo design", quantity: "1", unitPrice: "$900.00", amount: "$900.00", tax: null }],
  totals: [{ label: "Total", amount: "$900.00" }, { label: "Amount due", amount: "$900.00" }],
  amountDue: "$900.00",
};

test("the subject says what, from whom, how much and by when", () => {
  const email = composeInvoiceEmail(view, "ada@example.com", "Ada & Co", null);
  assert.equal(email.subject, "Invoice INV-2026-0007 from Brightside Studio: $900.00 due 1 Apr 2026");
  assert.equal(email.to, "ada@example.com");
});

test("the text greets, links and closes", () => {
  const email = composeInvoiceEmail(view, "ada@example.com", "Ada & Co", "https://pay.test/checkout?x=1");
  const lines = email.text.split("\n");
  assert.deepEqual(lines.slice(0, 5), [
    "Hello Ada & Co,",
    "",
    "Please find invoice INV-2026-0007 for $900.00 below.",
    "You can pay it online: https://pay.test/checkout?x=1",
    "",
  ]);
  assert.ok(email.text.endsWith("Thank you,\nBrightside Studio\n"));
});

test("without a link there is no blank line doubled", () => {
  const email = composeInvoiceEmail(view, "ada@example.com", "Ada & Co", null);
  assert.ok(email.text.startsWith("Hello Ada & Co,\n\nPlease find invoice INV-2026-0007 for $900.00 below.\n\nBrightside Studio"));
});

test("the HTML escapes the name and the link", () => {
  const email = composeInvoiceEmail(view, "ada@example.com", "Ada & Co", "https://pay.test/checkout?a=1&b=2");
  assert.ok(email.html.includes("<p>Hello Ada &amp; Co,</p>"));
  assert.ok(email.html.includes('href="https://pay.test/checkout?a=1&amp;b=2"'));
});
