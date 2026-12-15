import { test } from "node:test";
import assert from "node:assert/strict";
import { delimiterNamed, dialectField, dialectLine } from "../../../src/reports/output/csv-dialect.ts";
import { amountCell } from "../../../src/export/csv.ts";

test("knows three delimiters by name", () => {
  assert.equal(delimiterNamed("comma"), ",");
  assert.equal(delimiterNamed("semicolon"), ";");
  assert.equal(delimiterNamed("tab"), "\t");
  assert.equal(delimiterNamed("pipe"), undefined);
});

test("quotes a field that holds the delimiter", () => {
  assert.equal(dialectField("Smith; Jones", ";"), '"Smith; Jones"');
  assert.equal(dialectField("Smith; Jones", ","), "Smith; Jones");
  assert.equal(dialectField("a\tb", "\t"), '"a\tb"');
});

test("a field quoted for its comma is not quoted twice", () => {
  assert.equal(dialectField("Smith, Jones", ";"), '"Smith, Jones"');
  assert.equal(dialectField('say "hi"; then', ";"), '"say ""hi""; then"');
});

test("formulas are defused whatever the delimiter", () => {
  assert.equal(dialectField("=SUM(A1)", ";"), "'=SUM(A1)");
  assert.equal(dialectField(amountCell("-5.00"), ";"), "-5.00");
});

test("lines end in CRLF", () => {
  assert.equal(dialectLine(["a", 1, null, amountCell("2.50")], ";"), "a;1;;2.50\r\n");
});
