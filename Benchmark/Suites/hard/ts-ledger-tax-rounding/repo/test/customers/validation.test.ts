import { test } from "node:test";
import assert from "node:assert/strict";
import { parseCustomerChanges, parseNewCustomer } from "../../src/customers/validation.ts";
import { ValidationError } from "../../src/util/errors.ts";

test("reads a new customer, leaving defaults to the service", () => {
  assert.deepEqual(parseNewCustomer({ name: "Ada", email: "ada@example.com", currency: "chf" }), {
    name: "Ada",
    email: "ada@example.com",
    currency: "CHF",
    locale: undefined,
    payment_terms_days: undefined,
    tax_exempt: undefined,
    tax_id: undefined,
    address: undefined,
  });
});

test("an address needs its parts", () => {
  assert.throws(
    () => parseNewCustomer({ name: "Ada", email: "ada@example.com", currency: "USD", address: { line1: "1 Main St", country: "US" } }),
    (error: unknown) => error instanceof ValidationError && error.field === "address.city",
  );
});

test("changes carry only what was sent", () => {
  assert.deepEqual(parseCustomerChanges({ tax_exempt: true }), { tax_exempt: true });
  assert.deepEqual(parseCustomerChanges({ tax_id: null, address: null }), { tax_id: null, address: null });
  assert.deepEqual(parseCustomerChanges({}), {});
});
