import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { REPORTS } from "../../src/reports/definitions/index.ts";
import { availableColumns } from "../../src/reports/report.ts";

const doc = await readFile(new URL("../../docs/reports.md", import.meta.url), "utf8");

function section(id: string): string {
  const start = doc.indexOf(`\n### ${id}\n`);
  assert.notEqual(start, -1, `docs/reports.md has no section for ${id}`);
  const end = doc.indexOf("\n### ", start + 1);
  return doc.slice(start, end === -1 ? undefined : end);
}

test("every report has a section in docs/reports.md", () => {
  for (const report of REPORTS) section(report.id);
});

test("each section lists the report's columns, in order, as default or optional", () => {
  for (const report of REPORTS) {
    const rows = [...section(report.id).matchAll(/^\| `([a-z0-9_]+)` \| [^|]+ \| [^|]+ \| (default|optional) \|$/gm)];
    assert.deepEqual(
      rows.map((row) => row[1]),
      availableColumns(report),
      report.id,
    );
    assert.deepEqual(
      rows.map((row) => row[2]),
      availableColumns(report).map((id) => (report.columns.includes(id) ? "default" : "optional")),
      report.id,
    );
  }
});

test("the API reference points to the reports document", async () => {
  const api = await readFile(new URL("../../docs/api.md", import.meta.url), "utf8");
  assert.match(api, /\(reports\.md\)/);
});
