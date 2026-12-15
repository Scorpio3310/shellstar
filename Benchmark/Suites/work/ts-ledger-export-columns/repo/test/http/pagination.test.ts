import { test } from "node:test";
import assert from "node:assert/strict";
import { pageBody, parsePage } from "../../src/http/pagination.ts";
import { ApiError } from "../../src/http/errors.ts";

const page = (query: string) => parsePage(new URLSearchParams(query));

test("defaults to the first page of 20", () => {
  assert.deepEqual(page(""), { page: 1, per_page: 20, offset: 0, limit: 20 });
});

test("works out the offset", () => {
  assert.deepEqual(page("page=3&per_page=25"), { page: 3, per_page: 25, offset: 50, limit: 25 });
});

test("refuses what is not a whole number in range", () => {
  for (const [query, param] of [["page=0", "page"], ["page=1.5", "page"], ["per_page=0", "per_page"], ["per_page=101", "per_page"], ["per_page=", "per_page"], ["per_page=+5", "per_page"]]) {
    assert.throws(
      () => page(query),
      (error: unknown) => error instanceof ApiError && error.status === 400 && error.code === "invalid_parameter" && error.param === param,
      query,
    );
  }
});

test("a page's body says where it is", () => {
  assert.deepEqual(pageBody(["a"], page("page=2&per_page=1"), 7), { data: ["a"], page: 2, per_page: 1, total: 7 });
});
