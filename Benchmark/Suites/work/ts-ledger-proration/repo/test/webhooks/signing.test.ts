import { test } from "node:test";
import assert from "node:assert/strict";
import { signatureHeader, verifySignature } from "../../src/webhooks/signing.ts";

const at = new Date("2026-03-02T09:00:00.000Z");
const body = '{"id":"evt_000001"}';

test("signs the time and the body", () => {
  const header = signatureHeader(body, "whsec_abc", at);
  assert.match(header, /^t=1772442000,v1=[0-9a-f]{64}$/);
  assert.equal(header, signatureHeader(body, "whsec_abc", at));
  assert.notEqual(header, signatureHeader(body + " ", "whsec_abc", at));
});

test("verifies a signature made with the same secret", () => {
  const header = signatureHeader(body, "whsec_abc", at);
  assert.equal(verifySignature(header, body, "whsec_abc", at), true);
  assert.equal(verifySignature(header, body, "whsec_other", at), false);
  assert.equal(verifySignature(header, '{"id":"evt_000002"}', "whsec_abc", at), false);
});

test("refuses old or future signatures", () => {
  const header = signatureHeader(body, "whsec_abc", at);
  assert.equal(verifySignature(header, body, "whsec_abc", new Date(at.getTime() + 299_000)), true);
  assert.equal(verifySignature(header, body, "whsec_abc", new Date(at.getTime() + 301_000)), false);
  assert.equal(verifySignature(header, body, "whsec_abc", new Date(at.getTime() - 301_000)), false);
  assert.equal(verifySignature(header, body, "whsec_abc", new Date(at.getTime() + 3_600_000), 7200), true);
});

test("accepts any of several signatures, as during a secret roll", () => {
  const good = signatureHeader(body, "whsec_new", at).split(",")[1];
  assert.equal(verifySignature(`t=1772442000,v1=${"0".repeat(64)},${good}`, body, "whsec_new", at), true);
});

test("refuses headers it cannot read", () => {
  for (const header of ["", "t=1772442000", "v1=abc", "t=soon,v1=" + "0".repeat(64), "t=1772442000,v1=xyz"]) {
    assert.equal(verifySignature(header, body, "whsec_abc", at), false, header);
  }
});
