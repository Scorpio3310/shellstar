import { test } from "node:test";
import assert from "node:assert/strict";
import { escapeHtml, padLeft, padRight, pluralize, squish, truncate } from "../../src/util/strings.ts";

test("escapes everything HTML treats as markup", () => {
  assert.equal(escapeHtml(`<a href="x">Tom & Jerry's</a>`), "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;");
});

test("pads to a width and leaves longer text alone", () => {
  assert.equal(padRight("ab", 4), "ab  ");
  assert.equal(padLeft("ab", 4), "  ab");
  assert.equal(padLeft("abcdef", 4), "abcdef");
});

test("truncates with an ellipsis", () => {
  assert.equal(truncate("Consulting services", 10), "Consultin…");
  assert.equal(truncate("Short", 10), "Short");
  assert.equal(truncate("ab", 1), "a");
});

test("squishes white space", () => {
  assert.equal(squish("  Brightside \n  Studio\t"), "Brightside Studio");
});

test("pluralizes counts", () => {
  assert.equal(pluralize(1, "day"), "1 day");
  assert.equal(pluralize(3, "day"), "3 days");
  assert.equal(pluralize(2, "entry", "entries"), "2 entries");
});
