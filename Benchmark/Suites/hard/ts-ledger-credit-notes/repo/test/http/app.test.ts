import { test } from "node:test";
import assert from "node:assert/strict";
import { API_KEY, START, call, makeApp, testConfig } from "../helpers.ts";
import { createApp } from "../../src/app.ts";
import { createMemoryStore } from "../../src/store/memory-store.ts";
import { fixedClock } from "../../src/util/clock.ts";
import { sequentialIds } from "../../src/util/ids.ts";

test("health needs no key", async () => {
  const t = makeApp();
  const response = await t.app.handle({ method: "GET", url: "/health" });
  assert.equal(response.status, 200);
  assert.deepEqual(JSON.parse(response.body), { status: "ok", version: "4.2.1" });
});

test("everything under /v1 needs a valid key", async () => {
  const t = makeApp();
  for (const authorization of [undefined, "", "Bearer", "Bearer wrong", `Basic ${API_KEY}`]) {
    const response = await t.app.handle({ method: "GET", url: "/v1/customers", headers: authorization === undefined ? {} : { authorization } });
    assert.equal(response.status, 401, String(authorization));
    assert.equal(JSON.parse(response.body).error.code, "unauthorized");
  }
  const ok = await t.app.handle({ method: "GET", url: "/v1/customers", headers: { Authorization: `bearer ${API_KEY}` } });
  assert.equal(ok.status, 200);
});

test("an unknown route is a JSON 404 and a wrong method a 405", async () => {
  const t = makeApp();
  const missing = await call(t, "GET", "/v1/nothing-here");
  assert.equal(missing.status, 404);
  assert.equal(missing.body.error.code, "not_found");
  const wrong = await call(t, "PUT", "/v1/customers");
  assert.equal(wrong.status, 405);
  assert.equal(wrong.headers["allow"], "GET, POST");
});

test("a body that is not JSON, or not an object, is refused", async () => {
  const t = makeApp();
  const broken = await call(t, "POST", "/v1/customers", "{name: oops");
  assert.equal(broken.status, 400);
  assert.equal(broken.body.error.code, "invalid_json");
  const list = await call(t, "POST", "/v1/customers", "[1, 2]");
  assert.equal(list.status, 400);
  assert.equal(list.body.error.code, "invalid_parameter");
  const form = await call(t, "POST", "/v1/customers", "name=x", { "content-type": "application/x-www-form-urlencoded" });
  assert.equal(form.status, 415);
});

test("every response carries a request id, the client's when it sent one", async () => {
  const t = makeApp();
  const given = await call(t, "GET", "/v1/customers", undefined, { "x-request-id": "req-abc.123" });
  assert.equal(given.headers["x-request-id"], "req-abc.123");
  const made = await call(t, "GET", "/v1/customers", undefined, { "x-request-id": "bad id with spaces" });
  assert.match(made.headers["x-request-id"], /^[0-9a-f-]{36}$/);
});

test("changes are saved before the response, reads are not", async () => {
  const t = makeApp();
  let saves = 0;
  const save = t.store.save.bind(t.store);
  t.store.save = async () => {
    saves += 1;
    await save();
  };
  await call(t, "GET", "/v1/customers");
  assert.equal(saves, 0);
  await call(t, "POST", "/v1/customers", { name: "A", email: "a@example.com", currency: "USD" });
  assert.equal(saves, 1);
  await call(t, "POST", "/v1/customers", { name: "A", email: "a@example.com", currency: "USD" });
  assert.equal(saves, 1, "a refused request saves nothing");
});

test("an unexpected error is a 500 that gives nothing away, and is logged", async () => {
  const logged: string[] = [];
  const store = createMemoryStore();
  store.customers.all = () => {
    throw new Error("disk on fire");
  };
  const app = createApp({ store, clock: fixedClock(START), ids: sequentialIds(), config: testConfig() }, { log: (line) => logged.push(line) });
  const response = await app.handle({ method: "GET", url: "/v1/customers", headers: { authorization: `Bearer ${API_KEY}` } });
  assert.equal(response.status, 500);
  assert.deepEqual(JSON.parse(response.body), { error: { code: "internal_error", message: "Something went wrong on our side" } });
  assert.equal(logged.length, 1);
  assert.match(logged[0], /disk on fire/);
});
