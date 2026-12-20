import { test } from "node:test";
import assert from "node:assert/strict";
import { ApiError, toResponse } from "../../src/http/errors.ts";
import { ConflictError, NotFoundError, ValidationError } from "../../src/util/errors.ts";
import { CurrencyMismatchError } from "../../src/money/money.ts";

const body = (error: unknown) => {
  const response = toResponse(error);
  return [response.status, JSON.parse(response.body)];
};

test("maps the domain's errors to statuses and codes", () => {
  assert.deepEqual(body(new ValidationError("bad", "amount")), [400, { error: { code: "invalid_parameter", message: "bad", param: "amount" } }]);
  assert.deepEqual(body(new NotFoundError("invoice", "inv_1")), [404, { error: { code: "not_found", message: "No such invoice: inv_1" } }]);
  assert.deepEqual(body(new ConflictError("overpayment", "too much")), [409, { error: { code: "overpayment", message: "too much" } }]);
  assert.deepEqual(body(new CurrencyMismatchError("USD", "EUR"))[0], 400);
  assert.deepEqual(body(new ApiError(418, "teapot", "short and stout")), [418, { error: { code: "teapot", message: "short and stout" } }]);
});

test("a validation error without a field has no param", () => {
  assert.deepEqual(body(new ValidationError("body must be a JSON object")), [400, { error: { code: "invalid_parameter", message: "body must be a JSON object" } }]);
});

test("responses are JSON", () => {
  assert.equal(toResponse(new ApiError(400, "x", "y")).headers["content-type"], "application/json; charset=utf-8");
});
