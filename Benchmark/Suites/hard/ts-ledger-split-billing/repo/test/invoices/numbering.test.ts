import { test } from "node:test";
import assert from "node:assert/strict";
import { isDocumentNumber, nextCreditNoteNumber, nextInvoiceNumber } from "../../src/invoices/numbering.ts";
import { MemorySequences } from "../../src/store/sequences.ts";

test("numbers invoices per year without gaps", () => {
  const sequences = new MemorySequences();
  assert.equal(nextInvoiceNumber(sequences, 2026), "INV-2026-0001");
  assert.equal(nextInvoiceNumber(sequences, 2026), "INV-2026-0002");
  assert.equal(nextInvoiceNumber(sequences, 2027), "INV-2027-0001");
  assert.equal(nextInvoiceNumber(sequences, 2026), "INV-2026-0003");
});

test("credit notes count on their own", () => {
  const sequences = new MemorySequences({ "invoice:2026": 41 });
  assert.equal(nextCreditNoteNumber(sequences, 2026), "CN-2026-0001");
  assert.equal(nextInvoiceNumber(sequences, 2026), "INV-2026-0042");
});

test("numbers grow past four digits", () => {
  const sequences = new MemorySequences({ "invoice:2026": 9999 });
  assert.equal(nextInvoiceNumber(sequences, 2026), "INV-2026-10000");
});

test("recognises document numbers", () => {
  assert.ok(isDocumentNumber("INV-2026-0001"));
  assert.ok(isDocumentNumber("CN-2026-0012"));
  assert.equal(isDocumentNumber("INV-26-1"), false);
  assert.equal(isDocumentNumber("inv_000001"), false);
});
