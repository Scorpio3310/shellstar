import { test } from "node:test";
import assert from "node:assert/strict";
import { renderInvoiceText } from "../../src/render/invoice-text.ts";
import type { InvoiceView } from "../../src/render/view.ts";

function view(overrides: Partial<InvoiceView> = {}): InvoiceView {
  return {
    title: "INVOICE",
    number: "INV-2026-0003",
    status: "open",
    issued: "2 Mar 2026",
    due: "16 Mar 2026",
    terms: "Net 14",
    poNumber: null,
    memo: null,
    company: { name: "Brightside Studio", email: "billing@brightside.example", address: [], tax_id: null },
    billTo: ["Harbour Coffee", "ap@harbour.example"],
    lines: [{ description: "A description far too long to fit in the column it is given", quantity: "1", unitPrice: "£10.00", amount: "£10.00", tax: null }],
    totals: [{ label: "Total", amount: "£10.00" }, { label: "Amount due", amount: "£10.00" }],
    amountDue: "£10.00",
    ...overrides,
  };
}

test("every line is 76 columns or less", () => {
  for (const line of renderInvoiceText(view()).split("\n")) assert.ok(line.length <= 76, line);
});

test("long descriptions are cut with an ellipsis", () => {
  assert.match(renderInvoiceText(view()), /^A description far too long to fit… +1 +£10\.00 +£10\.00$/m);
});

test("the heading puts the company left and the number right", () => {
  const first = renderInvoiceText(view()).split("\n")[0];
  assert.equal(first.length, 76);
  assert.ok(first.startsWith("Brightside Studio "));
  assert.ok(first.endsWith(" INVOICE INV-2026-0003"));
});

test("the memo comes last", () => {
  assert.ok(renderInvoiceText(view({ memo: "Bank: 12-34-56 87654321" })).endsWith("\nBank: 12-34-56 87654321\n"));
});
