import { test } from "node:test";
import assert from "node:assert/strict";
import { allocate, money } from "../../src/money/money.ts";

const minors = (parts: { minor: number }[]) => parts.map((part) => part.minor);

test("splits evenly when it can", () => {
  assert.deepEqual(minors(allocate(money(900, "USD"), [1, 1, 1])), [300, 300, 300]);
});

test("gives the odd cents to the earliest parts", () => {
  assert.deepEqual(minors(allocate(money(100, "USD"), [1, 1, 1])), [34, 33, 33]);
  assert.deepEqual(minors(allocate(money(101, "USD"), [1, 1, 1])), [34, 34, 33]);
});

test("follows the weights", () => {
  assert.deepEqual(minors(allocate(money(1000, "EUR"), [1, 3])), [250, 750]);
  assert.deepEqual(minors(allocate(money(1001, "EUR"), [1, 3])), [250, 751]);
});

test("the parts always add up to the whole", () => {
  for (const total of [1, 7, 99, 1000, 123457]) {
    for (const weights of [[1, 1], [1, 2, 3], [5, 0, 5], [7, 11, 13, 17]]) {
      const parts = allocate(money(total, "USD"), weights);
      assert.equal(parts.reduce((a, b) => a + b.minor, 0), total, `${total} over ${weights}`);
    }
  }
});

test("a zero weight gets nothing", () => {
  assert.deepEqual(minors(allocate(money(101, "USD"), [1, 0, 1])), [51, 0, 50]);
});

test("splits negative amounts too", () => {
  assert.deepEqual(minors(allocate(money(-100, "USD"), [1, 1, 1])), [-34, -33, -33]);
});

test("refuses weights it cannot use", () => {
  assert.throws(() => allocate(money(1, "USD"), []), RangeError);
  assert.throws(() => allocate(money(1, "USD"), [0, 0]), RangeError);
  assert.throws(() => allocate(money(1, "USD"), [1.5]), RangeError);
  assert.throws(() => allocate(money(1, "USD"), [-1, 2]), RangeError);
});
