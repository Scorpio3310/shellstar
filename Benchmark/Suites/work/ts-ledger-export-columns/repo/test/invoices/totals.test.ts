import { test } from "node:test";
import assert from "node:assert/strict";
import { computeTotals, lineNet } from "../../src/invoices/totals.ts";
import type { Invoice, LineItem } from "../../src/invoices/invoice.ts";
import type { TaxRate } from "../../src/tax/tax-rate.ts";
import type { Payment } from "../../src/payments/payment.ts";
import type { CreditNote } from "../../src/credit-notes/credit-note.ts";

const VAT: TaxRate = { id: "txr_vat", name: "VAT", percent: "20", country: "GB", active: true, created_at: "2026-01-01T00:00:00.000Z" };
const REDUCED: TaxRate = { id: "txr_red", name: "VAT reduced", percent: "5", country: "GB", active: true, created_at: "2026-01-01T00:00:00.000Z" };
const RATES = new Map([[VAT.id, VAT], [REDUCED.id, REDUCED]]);

let lineCount = 0;
function item(quantity: string, unitPrice: string, taxRate: string | null = null): LineItem {
  lineCount += 1;
  return { id: `li_${lineCount}`, description: "Item", quantity, unit_price: unitPrice, tax_rate_id: taxRate };
}

function invoice(lines: LineItem[], status: Invoice["status"] = "open", currency = "GBP"): Invoice {
  return {
    id: "inv_1",
    number: "INV-2026-0001",
    customer_id: "cus_1",
    currency,
    status,
    lines,
    memo: null,
    po_number: null,
    created_at: "2026-03-02T09:00:00.000Z",
    issued_on: "2026-03-02",
    due_on: "2026-04-01",
    paid_at: null,
    voided_at: null,
    marked_uncollectible_at: null,
  };
}

function totals(inv: Invoice, extra: { exempt?: boolean; payments?: Payment[]; credits?: CreditNote[] } = {}) {
  return computeTotals({ invoice: inv, taxRates: RATES, taxExempt: extra.exempt ?? false, payments: extra.payments ?? [], creditNotes: extra.credits ?? [] });
}

test("a line's net is quantity times unit price, rounded half up", () => {
  assert.equal(lineNet(item("3", "19.99"), "GBP").minor, 5997);
  assert.equal(lineNet(item("2.5", "140.00"), "USD").minor, 35000);
  assert.equal(lineNet(item("3", "0.335"), "USD").minor, 101);
  assert.equal(lineNet(item("1", "0.125"), "EUR").minor, 13);
});

test("rounds each line before summing", () => {
  const result = totals(invoice([item("1", "0.005"), item("1", "0.005"), item("1", "0.005")]));
  assert.equal(result.subtotal.minor, 3);
});

test("works out tax per line and adds it up", () => {
  const result = totals(invoice([item("1", "10.03", VAT.id), item("1", "10.03", VAT.id)]));
  assert.deepEqual(result.lines.map((line) => line.tax.minor), [201, 201]);
  assert.equal(result.tax.minor, 402);
  assert.equal(result.total.minor, 2006 + 402);
});

test("summarizes tax per rate in the order the rates appear", () => {
  const result = totals(invoice([item("1", "100", REDUCED.id), item("2", "50", VAT.id), item("1", "20", REDUCED.id)]));
  assert.deepEqual(
    result.taxSummary.map((entry) => [entry.rate.id, entry.net.minor, entry.tax.minor]),
    [[REDUCED.id, 12000, 600], [VAT.id, 10000, 2000]],
  );
});

test("a tax-exempt customer pays no tax", () => {
  const result = totals(invoice([item("1", "100", VAT.id)]), { exempt: true });
  assert.equal(result.tax.minor, 0);
  assert.equal(result.total.minor, 10000);
  assert.deepEqual(result.taxSummary, []);
});

test("payments and credit notes lower what is due", () => {
  const payment: Payment = {
    id: "pay_1", invoice_id: "inv_1", amount_minor: 5000, currency: "GBP", method: "card", reference: null,
    received_on: "2026-03-05", created_at: "2026-03-05T10:00:00.000Z",
  };
  const credit: CreditNote = {
    id: "cn_1", number: "CN-2026-0001", invoice_id: "inv_1", amount_minor: 1000, currency: "GBP", reason: "Late delivery",
    created_at: "2026-03-06T10:00:00.000Z",
  };
  const result = totals(invoice([item("1", "100", VAT.id)]), { payments: [payment], credits: [credit] });
  assert.equal(result.total.minor, 12000);
  assert.equal(result.paid.minor, 5000);
  assert.equal(result.credited.minor, 1000);
  assert.equal(result.due.minor, 6000);
});

test("nothing is due on a void invoice", () => {
  const result = totals(invoice([item("1", "100")], "void"));
  assert.equal(result.total.minor, 10000);
  assert.equal(result.due.minor, 0);
});

test("an invoice without lines comes to nothing", () => {
  const result = totals(invoice([], "draft", "EUR"));
  assert.deepEqual([result.subtotal.minor, result.tax.minor, result.total.minor, result.due.minor], [0, 0, 0, 0]);
  assert.equal(result.total.currency, "EUR");
});
