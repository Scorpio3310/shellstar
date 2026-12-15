import { test } from "node:test";
import assert from "node:assert/strict";
import { REPORTS } from "../../src/reports/definitions/index.ts";
import { createColumnRegistry } from "../../src/reports/columns/registry.ts";
import { isSummable } from "../../src/reports/columns/column.ts";
import { availableColumns } from "../../src/reports/report.ts";
import { putLayout, report, seedQuarter } from "./fixtures.ts";

/**
 * What every report promises, checked for each one: a report added later gets these tests for nothing.
 * The quarter's data has something for every report.
 */

const registry = createColumnRegistry(REPORTS);

function query(id: string): Record<string, string> {
  const definition = REPORTS.find((found) => found.id === id)!;
  return definition.params.includes("period") ? { from: "2026-01-01", to: "2026-03-31" } : definition.params.includes("as_of") ? { as_of: "2026-03-31" } : {};
}

test("report ids are unique, lower-case and hyphenated", () => {
  const ids = REPORTS.map((definition) => definition.id);
  assert.equal(new Set(ids).size, ids.length);
  for (const id of ids) assert.match(id, /^[a-z][a-z0-9]*(-[a-z0-9]+)*$/);
});

test("every report has a title and a one-sentence description", () => {
  for (const definition of REPORTS) {
    assert.ok(definition.title.length > 0 && definition.title.length <= 40, definition.id);
    assert.match(definition.description, /^[A-Z].*\.$/, definition.id);
  }
});

test("a report's columns are its own: none twice, none both default and optional", () => {
  for (const definition of REPORTS) {
    const all = availableColumns(definition);
    assert.equal(new Set(all).size, all.length, definition.id);
    assert.ok(definition.columns.length > 0, definition.id);
  }
});

test("reports total only columns that add up, and only their own", () => {
  for (const definition of REPORTS) {
    for (const id of definition.totals) {
      assert.ok(availableColumns(definition).includes(id), `${definition.id}: ${id}`);
      assert.ok(isSummable(registry.require(id).kind), `${definition.id}: ${id} (${registry.require(id).kind})`);
    }
  }
});

test("every report with amounts says which currency they are in", () => {
  for (const definition of REPORTS) {
    const amounts = availableColumns(definition).some((id) => registry.require(id).kind === "amount");
    if (amounts) assert.ok(definition.columns.includes("currency"), definition.id);
  }
});

test("every report runs in every format on the quarter", async () => {
  const { t } = await seedQuarter();
  for (const definition of REPORTS) {
    const json = (await report(t, definition.id, query(definition.id))).body;
    assert.equal(json.report, definition.id);
    assert.equal(json.layout, "report");
    assert.deepEqual(
      json.columns.map((column: { id: string }) => column.id),
      definition.columns,
      definition.id,
    );
    for (const row of json.rows) assert.deepEqual(Object.keys(row), [...definition.columns], definition.id);
    const csv = await report(t, definition.id, { ...query(definition.id), format: "csv" });
    assert.equal(csv.text.split("\r\n")[0], definition.columns.join(","), definition.id);
    assert.equal(csv.text.split("\r\n").filter((line) => line !== "").length, json.rows.length + 1, definition.id);
    const text = await report(t, definition.id, { ...query(definition.id), format: "text" });
    assert.ok(text.text.startsWith(`${definition.title}\n`), definition.id);
    const html = await report(t, definition.id, { ...query(definition.id), format: "html" });
    assert.match(html.text, /^<section class="report"/, definition.id);
  }
});

test("an account layout can show every column of every report, in any order", async () => {
  const { t } = await seedQuarter();
  for (const definition of REPORTS) {
    const reversed = availableColumns(definition).reverse();
    const saved = (await putLayout(t, definition.id, "default", { columns: reversed })).body;
    assert.equal(saved.source, "account");
    assert.deepEqual(saved.columns, reversed, definition.id);
    const json = (await report(t, definition.id, query(definition.id))).body;
    assert.equal(json.layout, "account");
    for (const row of json.rows) assert.deepEqual(Object.keys(row), reversed, definition.id);
  }
});

test("a report refuses the parameters it does not take", async () => {
  const { t } = await seedQuarter();
  for (const definition of REPORTS) {
    const refused: Record<string, string> = {};
    if (!definition.params.includes("period")) refused.from = "2026-01-01";
    if (!definition.params.includes("customer")) refused.customer = "cus_000001";
    for (const [name, value] of Object.entries(refused)) {
      const reply = await t.app.handle({
        method: "GET",
        url: `/v1/reports/${definition.id}?${name}=${value}`,
        headers: { authorization: `Bearer ${t.config.apiKeys[0]}` },
        body: "",
      });
      assert.equal(reply.status, 400, `${definition.id} took ${name}`);
    }
  }
});
