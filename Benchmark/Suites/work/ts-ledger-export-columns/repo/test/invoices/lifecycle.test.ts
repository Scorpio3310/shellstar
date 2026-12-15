import { test } from "node:test";
import assert from "node:assert/strict";
import { assertDraft, assertMove, canMove, isPayable } from "../../src/invoices/lifecycle.ts";
import { ConflictError } from "../../src/util/errors.ts";
import type { Invoice } from "../../src/invoices/invoice.ts";

function invoice(status: Invoice["status"]): Invoice {
  return {
    id: "inv_1", number: null, customer_id: "cus_1", currency: "USD", status, lines: [], memo: null, po_number: null,
    created_at: "2026-03-02T09:00:00.000Z", issued_on: null, due_on: null, paid_at: null, voided_at: null,
    marked_uncollectible_at: null,
  };
}

test("drafts can only be finalized", () => {
  assert.ok(canMove("draft", "open"));
  assert.equal(canMove("draft", "void"), false);
  assert.equal(canMove("draft", "paid"), false);
});

test("open invoices can be paid, voided or written off", () => {
  for (const to of ["paid", "void", "uncollectible"] as const) assert.ok(canMove("open", to), to);
  assert.equal(canMove("open", "draft"), false);
});

test("an uncollectible invoice can still be paid or voided", () => {
  assert.ok(canMove("uncollectible", "paid"));
  assert.ok(canMove("uncollectible", "void"));
  assert.equal(canMove("uncollectible", "open"), false);
});

test("paid and void are final", () => {
  for (const from of ["paid", "void"] as const) {
    for (const to of ["draft", "open", "paid", "void", "uncollectible"] as const) assert.equal(canMove(from, to), false, `${from} → ${to}`);
  }
});

test("a refused move is a conflict that says why", () => {
  assert.throws(
    () => assertMove(invoice("paid"), "void"),
    (error: unknown) => error instanceof ConflictError && error.code === "invalid_state" && /paid invoice cannot become void/.test(error.message),
  );
});

test("only drafts can be changed", () => {
  assertDraft(invoice("draft"));
  assert.throws(() => assertDraft(invoice("open")), ConflictError);
});

test("payments go only to open and uncollectible invoices", () => {
  assert.deepEqual(
    (["draft", "open", "paid", "void", "uncollectible"] as const).filter((status) => isPayable(invoice(status))),
    ["open", "uncollectible"],
  );
});
