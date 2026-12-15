import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, del, get, makeApp, patch, post } from "../helpers.ts";
import type { TestApp } from "../helpers.ts";
import { deliverDue } from "../../src/webhooks/dispatcher.ts";
import type { OutgoingRequest, Sender } from "../../src/webhooks/dispatcher.ts";
import { verifySignature } from "../../src/webhooks/signing.ts";

function recorder(statuses: (number | Error)[] = []) {
  const sent: OutgoingRequest[] = [];
  const send: Sender = async (request) => {
    sent.push(request);
    const next = statuses.shift() ?? 204;
    if (next instanceof Error) throw next;
    return next;
  };
  return { sent, send };
}

async function endpoint(t: TestApp, body: Record<string, unknown> = {}) {
  const reply = await post(t, "/v1/webhook_endpoints", { url: "https://hooks.example/ledger", ...body });
  assert.equal(reply.status, 201, reply.text);
  return reply.body;
}

const deliver = (t: TestApp, send: Sender) => deliverDue(t.app.services.deps, send);

test("an endpoint is shown its secret once", async () => {
  const t = makeApp();
  const created = await endpoint(t, { description: "CRM sync" });
  assert.match(created.secret, /^whsec_[A-Za-z0-9_-]{32}$/);
  const read = (await get(t, `/v1/webhook_endpoints/${created.id}`)).body;
  assert.equal(read.secret, undefined);
  assert.equal(read.description, "CRM sync");
  const rolled = (await post(t, `/v1/webhook_endpoints/${created.id}/roll_secret`)).body;
  assert.notEqual(rolled.secret, created.secret);
});

test("endpoint URLs are https, or http on this machine", async () => {
  const t = makeApp();
  assert.equal((await post(t, "/v1/webhook_endpoints", { url: "http://hooks.example/x" })).body.error.param, "url");
  assert.equal((await post(t, "/v1/webhook_endpoints", { url: "https://user:pw@hooks.example/x" })).body.error.param, "url");
  assert.equal((await post(t, "/v1/webhook_endpoints", { url: "not a url" })).body.error.param, "url");
  assert.equal((await post(t, "/v1/webhook_endpoints", { url: "http://localhost:4000/hooks" })).status, 201);
  assert.equal((await post(t, "/v1/webhook_endpoints", { url: "https://h.example", events: ["invoice.eaten"] })).body.error.param, "events[0]");
});

test("delivers signed events to the endpoints that want them", async () => {
  const t = makeApp();
  const all = await endpoint(t);
  const invoicesOnly = await endpoint(t, { url: "https://other.example/hook", events: ["invoice.created"] });
  const customer = await createCustomer(t);
  const { sent, send } = recorder();
  const report = await deliver(t, send);
  assert.deepEqual(report, { attempted: 1, succeeded: 1, retrying: 0, failed: 0 });
  assert.equal(sent.length, 1);
  const [request] = sent;
  assert.equal(request.url, "https://hooks.example/ledger");
  assert.equal(request.headers["ledger-event-type"], "customer.created");
  const payload = JSON.parse(request.body);
  assert.equal(payload.subject, customer.id);
  assert.equal(payload.object, "event");
  assert.ok(verifySignature(request.headers["ledger-signature"], request.body, all.secret, t.clock.now()));
  assert.deepEqual((await get(t, `/v1/webhook_endpoints/${invoicesOnly.id}/deliveries`)).body.data, []);
});

test("a failed delivery is retried on the schedule, then given up", async () => {
  const t = makeApp();
  const hook = await endpoint(t);
  await createCustomer(t);
  const { sent, send } = recorder([500, new Error("connect ECONNREFUSED"), 503, 503, 503, 503, 503, 503]);
  assert.deepEqual(await deliver(t, send), { attempted: 1, succeeded: 0, retrying: 1, failed: 0 });
  assert.deepEqual(await deliver(t, send), { attempted: 0, succeeded: 0, retrying: 0, failed: 0 }, "not due yet");
  t.clock.advance(60_000);
  await deliver(t, send);
  let [delivery] = (await get(t, `/v1/webhook_endpoints/${hook.id}/deliveries`)).body.data;
  assert.equal(delivery.attempts, 2);
  assert.equal(delivery.last_status, null);
  assert.equal(delivery.last_error, "connect ECONNREFUSED");
  assert.equal(delivery.next_attempt_at, "2026-03-02T09:06:00.000Z");
  for (const minutes of [5, 30, 120, 360, 720, 1440]) {
    t.clock.advance(minutes * 60_000);
    await deliver(t, send);
  }
  [delivery] = (await get(t, `/v1/webhook_endpoints/${hook.id}/deliveries`)).body.data;
  assert.equal(delivery.status, "failed");
  assert.equal(delivery.attempts, 8);
  assert.equal(delivery.last_error, "answered 503");
  assert.equal(sent.length, 8);
});

test("a delivery can be sent again by hand", async () => {
  const t = makeApp();
  const hook = await endpoint(t);
  await createCustomer(t);
  await deliver(t, recorder([410]).send);
  const [first] = (await get(t, `/v1/webhook_endpoints/${hook.id}/deliveries?status=pending`)).body.data;
  const again = await post(t, `/v1/webhook_deliveries/${first.id}/redeliver`);
  assert.equal(again.body.attempts, 0);
  await deliver(t, recorder([200]).send);
  assert.equal((await get(t, `/v1/webhook_deliveries/${first.id}`)).body.status, "succeeded");
});

test("disabled and deleted endpoints get nothing", async () => {
  const t = makeApp();
  const paused = await endpoint(t);
  const gone = await endpoint(t, { url: "https://gone.example/hook" });
  await patch(t, `/v1/webhook_endpoints/${paused.id}`, { active: false });
  await createCustomer(t);
  await del(t, `/v1/webhook_endpoints/${gone.id}`);
  const { sent, send } = recorder();
  assert.deepEqual(await deliver(t, send), { attempted: 0, succeeded: 0, retrying: 0, failed: 0 });
  assert.equal(sent.length, 0);
  assert.equal((await get(t, `/v1/webhook_endpoints/${gone.id}`)).status, 404);
});
