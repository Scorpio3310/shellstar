import { test } from "node:test";
import assert from "node:assert/strict";
import {
  asInput,
  nested,
  optionalInteger,
  optionalString,
  rejectUnknown,
  requireCurrency,
  requireDate,
  requireDecimal,
  requireEmail,
  requireOneOf,
  requireString,
} from "../../src/validation/fields.ts";
import { ValidationError } from "../../src/util/errors.ts";

function problem(read: () => unknown): [string | null, string] | null {
  try {
    read();
    return null;
  } catch (error) {
    if (!(error instanceof ValidationError)) throw error;
    return [error.field, error.message];
  }
}

test("a body must be an object", () => {
  for (const value of [null, [], "x", 3]) assert.deepEqual(problem(() => asInput(value)), [null, "body must be a JSON object"]);
});

test("strings are trimmed, squished and bounded", () => {
  assert.equal(requireString({ name: "  Ada \n Lovelace " }, "name"), "Ada Lovelace");
  assert.deepEqual(problem(() => requireString({ name: "   " }, "name")), ["name", "name must not be empty"]);
  assert.deepEqual(problem(() => requireString({ name: "abcdef" }, "name", 5)), ["name", "name must be at most 5 characters"]);
  assert.deepEqual(problem(() => requireString({}, "name")), ["name", "name must be a string"]);
});

test("optional strings tell absent from cleared", () => {
  assert.equal(optionalString({}, "memo"), undefined);
  assert.equal(optionalString({ memo: null }, "memo"), null);
  assert.equal(optionalString({ memo: " hi " }, "memo"), "hi");
});

test("emails, currencies, dates and choices", () => {
  assert.equal(requireEmail({ email: "a@b.example" }), "a@b.example");
  assert.equal(problem(() => requireEmail({ email: "a@b" }))?.[0], "email");
  assert.equal(requireCurrency({ currency: " eur " }), "EUR");
  assert.equal(problem(() => requireCurrency({ currency: "EURO" }))?.[0], "currency");
  assert.equal(requireDate({ on: "2026-02-28" }, "on"), "2026-02-28");
  assert.equal(problem(() => requireDate({ on: "2026-02-29" }, "on"))?.[0], "on");
  assert.equal(requireOneOf({ m: "card" }, "m", ["card", "cash"]), "card");
  assert.deepEqual(problem(() => requireOneOf({ m: "gold" }, "m", ["card", "cash"])), ["m", "m must be one of card, cash"]);
});

test("decimals come as strings, with a sign check when asked", () => {
  assert.equal(requireDecimal({ q: " 2.50 " }, "q"), "2.50");
  assert.equal(problem(() => requireDecimal({ q: 2.5 }, "q"))?.[0], "q");
  assert.deepEqual(problem(() => requireDecimal({ q: "0" }, "q", { positive: true })), ["q", "q must be more than zero"]);
  assert.deepEqual(problem(() => requireDecimal({ q: "-1" }, "q", { nonNegative: true })), ["q", "q must not be negative"]);
});

test("whole numbers in range", () => {
  assert.equal(optionalInteger({}, "n", 0, 10), undefined);
  assert.equal(optionalInteger({ n: 10 }, "n", 0, 10), 10);
  assert.equal(problem(() => optionalInteger({ n: 1.5 }, "n", 0, 10))?.[0], "n");
  assert.equal(problem(() => optionalInteger({ n: "3" }, "n", 0, 10))?.[0], "n");
});

test("unknown fields are named", () => {
  assert.deepEqual(problem(() => rejectUnknown({ a: 1, b: 2 }, ["a"])), ["b", "Unknown field: b"]);
});

test("nested errors carry their path", () => {
  assert.deepEqual(
    problem(() => nested("lines[3]", () => requireString({}, "description"))),
    ["lines[3].description", "lines[3].description must be a string"],
  );
});
