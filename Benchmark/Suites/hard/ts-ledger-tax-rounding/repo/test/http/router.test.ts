import { test } from "node:test";
import assert from "node:assert/strict";
import { Router } from "../../src/http/router.ts";
import { json } from "../../src/http/response.ts";

const handler = (name: string) => () => json(200, { name });

test("matches literal paths and parameters", () => {
  const router = new Router().get("/v1/invoices", handler("list")).get("/v1/invoices/:id", handler("one"));
  const match = router.match("GET", "/v1/invoices/inv_42");
  assert.equal(match.kind, "found");
  assert.deepEqual(match.kind === "found" && match.params, { id: "inv_42" });
  assert.equal(router.match("GET", "/v1/invoices/").kind, "found");
});

test("literal parts win over parameters, whatever the order", () => {
  const router = new Router().post("/v1/recurring/:id", handler("param")).post("/v1/recurring/run", handler("literal"));
  const match = router.match("POST", "/v1/recurring/run");
  assert.ok(match.kind === "found");
  assert.deepEqual(match.kind === "found" ? (match.handler as () => { body: string })().body : "", JSON.stringify({ name: "literal" }));
});

test("decodes parameters", () => {
  const router = new Router().get("/v1/things/:name", handler("x"));
  const match = router.match("GET", "/v1/things/a%20b");
  assert.deepEqual(match.kind === "found" && match.params, { name: "a b" });
  assert.equal(router.match("GET", "/v1/things/%E0%A4%A").kind, "none");
});

test("says which methods a path takes", () => {
  const router = new Router().get("/v1/x", handler("get")).post("/v1/x", handler("post"));
  assert.deepEqual(router.match("DELETE", "/v1/x"), { kind: "wrong-method", allowed: ["GET", "POST"] });
  assert.deepEqual(router.match("GET", "/v1/y"), { kind: "none" });
});
