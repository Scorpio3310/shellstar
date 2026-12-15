import { test } from "node:test";
import assert from "node:assert/strict";
import { amountCell, csvLine, escapeCell, parseCsv, toCsv } from "../../src/export/csv.ts";

test("quotes only what needs quoting", () => {
  assert.equal(escapeCell("plain"), "plain");
  assert.equal(escapeCell("a,b"), '"a,b"');
  assert.equal(escapeCell('say "hi"'), '"say ""hi"""');
  assert.equal(escapeCell("two\nlines"), '"two\nlines"');
  assert.equal(escapeCell(null), "");
  assert.equal(escapeCell(42), "42");
});

test("defuses text a spreadsheet would run", () => {
  for (const text of ["=SUM(A1:A9)", "+1", "-1", "@cmd", "\tx"]) {
    assert.ok(escapeCell(text).replace(/^"/, "").startsWith("'" + text[0]), text);
  }
  assert.equal(escapeCell("=1,2"), `"'=1,2"`);
});

test("amounts stay numbers, negative ones too", () => {
  assert.equal(escapeCell(amountCell("-12.50")), "-12.50");
  assert.equal(escapeCell("-12.50"), "'-12.50");
});

test("ends every record with CRLF", () => {
  assert.equal(csvLine(["a", "b"]), "a,b\r\n");
  assert.equal(toCsv(["x", "y"], [["1", "2"], ["3", null]]), "x,y\r\n1,2\r\n3,\r\n");
});

test("reads back what it writes", () => {
  const rows = [["name", "note"], ["Smith, Jones", 'He said "no"'], ["multi", "line\none"], ["", "empty first"]];
  assert.deepEqual(parseCsv(toCsv(rows[0], rows.slice(1))), rows);
});

test("reads LF-only files and a last line without a newline", () => {
  assert.deepEqual(parseCsv("a,b\n1,2"), [["a", "b"], ["1", "2"]]);
});
