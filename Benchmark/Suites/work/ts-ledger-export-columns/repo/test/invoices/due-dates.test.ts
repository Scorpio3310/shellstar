import { test } from "node:test";
import assert from "node:assert/strict";
import { daysOverdue, describeTerms, dueOn } from "../../src/invoices/due-dates.ts";
import type { Invoice } from "../../src/invoices/invoice.ts";

function open(dueOnDate: string | null, status: Invoice["status"] = "open"): Invoice {
  return {
    id: "inv_1", number: "INV-2026-0001", customer_id: "cus_1", currency: "USD", status, lines: [], memo: null,
    po_number: null, created_at: "2026-03-02T09:00:00.000Z", issued_on: "2026-03-02", due_on: dueOnDate, paid_at: null,
    voided_at: null, marked_uncollectible_at: null,
  };
}

test("the due date follows the payment terms", () => {
  assert.equal(dueOn("2026-03-02", 30), "2026-04-01");
  assert.equal(dueOn("2026-12-20", 14), "2027-01-03");
  assert.equal(dueOn("2026-03-02", 0), "2026-03-02");
});

test("counts days overdue", () => {
  assert.equal(daysOverdue(open("2026-04-01"), "2026-04-01"), 0);
  assert.equal(daysOverdue(open("2026-04-01"), "2026-04-02"), 1);
  assert.equal(daysOverdue(open("2026-04-01"), "2026-05-01"), 30);
  assert.equal(daysOverdue(open("2026-04-01"), "2026-03-15"), 0);
});

test("only open invoices are overdue", () => {
  assert.equal(daysOverdue(open("2026-04-01", "paid"), "2026-05-01"), 0);
  assert.equal(daysOverdue(open("2026-04-01", "uncollectible"), "2026-05-01"), 0);
  assert.equal(daysOverdue(open(null), "2026-05-01"), 0);
});

test("describes terms the way invoices print them", () => {
  assert.equal(describeTerms(30), "Net 30");
  assert.equal(describeTerms(0), "Due on receipt");
});
