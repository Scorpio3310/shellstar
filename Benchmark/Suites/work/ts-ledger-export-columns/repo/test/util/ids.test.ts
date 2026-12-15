import { test } from "node:test";
import assert from "node:assert/strict";
import { hasPrefix, randomIds, sequentialIds } from "../../src/util/ids.ts";

test("random ids carry their prefix and do not repeat", () => {
  const ids = new Set(Array.from({ length: 500 }, () => randomIds.next("inv")));
  assert.equal(ids.size, 500);
  for (const id of ids) assert.match(id, /^inv_[0-9a-z]{12}$/);
});

test("sequential ids count per prefix and sort in order", () => {
  const ids = sequentialIds();
  assert.equal(ids.next("inv"), "inv_000001");
  assert.equal(ids.next("cus"), "cus_000001");
  assert.equal(ids.next("inv"), "inv_000002");
  const many = Array.from({ length: 20 }, () => ids.next("pay"));
  assert.deepEqual([...many].sort(), many);
});

test("checks prefixes", () => {
  assert.ok(hasPrefix("inv_123", "inv"));
  assert.equal(hasPrefix("invoice_123", "inv"), false);
  assert.equal(hasPrefix("inv_", "inv"), false);
});
