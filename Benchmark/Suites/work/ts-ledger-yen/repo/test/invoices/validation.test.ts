import { test } from "node:test";
import assert from "node:assert/strict";
import { parseInvoiceChanges, parseLine, parseNewInvoice } from "../../src/invoices/validation.ts";
import { ValidationError } from "../../src/util/errors.ts";

function fieldOf(read: () => unknown): string | null {
  try {
    read();
  } catch (error) {
    if (error instanceof ValidationError) return error.field;
    throw error;
  }
  return "(no error)";
}

test("reads a new invoice", () => {
  const parsed = parseNewInvoice({
    customer: "cus_1",
    lines: [{ description: "  Design   work ", quantity: "2.5", unit_price: "80.00", tax_rate: "txr_1" }],
    memo: "Thanks",
  });
  assert.deepEqual(parsed, {
    customer_id: "cus_1",
    lines: [{ description: "Design work", quantity: "2.5", unit_price: "80.00", tax_rate_id: "txr_1", product_id: null }],
    memo: "Thanks",
    po_number: null,
  });
});

test("lines are optional on a draft", () => {
  assert.deepEqual(parseNewInvoice({ customer: "cus_1" }).lines, []);
});

test("amounts and quantities are strings, never JSON numbers", () => {
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: 2, unit_price: "1" })), "quantity");
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: "2", unit_price: 1.5 })), "unit_price");
});

test("quantities are positive and prices not negative", () => {
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: "0", unit_price: "1" })), "quantity");
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: "1", unit_price: "-1" })), "unit_price");
  assert.doesNotThrow(() => parseLine({ description: "Free sample", quantity: "1", unit_price: "0" }));
});

test("at most six decimals", () => {
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: "1.1234567", unit_price: "1" })), "quantity");
  assert.doesNotThrow(() => parseLine({ description: "x", quantity: "1", unit_price: "0.000125" }));
});

test("errors in lines name the line", () => {
  assert.equal(fieldOf(() => parseNewInvoice({ customer: "cus_1", lines: [{ description: "ok", quantity: "1", unit_price: "1" }, { description: "", quantity: "1", unit_price: "1" }] })), "lines[1].description");
});

test("unknown fields are refused", () => {
  assert.equal(fieldOf(() => parseNewInvoice({ customer: "cus_1", total: "100" })), "total");
  assert.equal(fieldOf(() => parseLine({ description: "x", quantity: "1", unit_price: "1", discount: "5" })), "discount");
});

test("changes may clear the memo but not move the invoice", () => {
  assert.deepEqual(parseInvoiceChanges({ memo: null }), { memo: null });
  assert.equal(fieldOf(() => parseInvoiceChanges({ customer: "cus_2" })), "customer");
});

test("a line that names a product may leave out the rest", () => {
  assert.deepEqual(parseLine({ product: "prod_1", quantity: "3" }), {
    description: null,
    quantity: "3",
    unit_price: null,
    tax_rate_id: null,
    product_id: "prod_1",
  });
  assert.equal(parseLine({ product: "prod_1", quantity: "3", unit_price: "9.50" }).unit_price, "9.50");
  assert.equal(fieldOf(() => parseLine({ quantity: "3" })), "unit_price");
});
