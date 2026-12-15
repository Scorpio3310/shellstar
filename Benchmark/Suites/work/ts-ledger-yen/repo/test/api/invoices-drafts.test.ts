import { test } from "node:test";
import assert from "node:assert/strict";
import { createCustomer, createDraft, del, get, issueInvoice, line, makeApp, patch, post } from "../helpers.ts";

test("a draft's lines and memo can change", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10.00")]);
  const reply = await patch(t, `/v1/invoices/${draft.id}`, {
    memo: "Revised",
    lines: [{ description: "Revised work", quantity: "2", unit_price: "15.00" }],
  });
  assert.equal(reply.status, 200);
  assert.equal(reply.body.memo, "Revised");
  assert.equal(reply.body.total, "30.00");
  assert.equal(reply.body.lines.length, 1);
});

test("lines can be added and removed one at a time", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10.00")]);
  const added = await post(t, `/v1/invoices/${draft.id}/lines`, { description: "Extra", quantity: "1", unit_price: "5.00" });
  assert.equal(added.status, 201);
  assert.equal(added.body.total, "15.00");
  const removed = await del(t, `/v1/invoices/${draft.id}/lines/${draft.lines[0].id}`);
  assert.equal(removed.body.total, "5.00");
  assert.deepEqual(removed.body.lines.map((l: { description: string }) => l.description), ["Extra"]);
});

test("removing a line that is not there is an error", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, [line("1", "10.00")]);
  assert.equal((await del(t, `/v1/invoices/${draft.id}/lines/li_nope`)).status, 400);
});

test("a finalized invoice cannot change", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("1", "10.00")]);
  for (const reply of [
    await patch(t, `/v1/invoices/${invoice.id}`, { memo: "Too late" }),
    await post(t, `/v1/invoices/${invoice.id}/lines`, { description: "x", quantity: "1", unit_price: "1" }),
    await del(t, `/v1/invoices/${invoice.id}`),
  ]) {
    assert.equal(reply.status, 409);
    assert.equal(reply.body.error.code, "invalid_state");
  }
});

test("a draft can be deleted", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const draft = await createDraft(t, customer.id, []);
  assert.equal((await del(t, `/v1/invoices/${draft.id}`)).status, 204);
  assert.equal((await get(t, `/v1/invoices/${draft.id}`)).status, 404);
});

test("duplicating makes a new draft with the same lines", async () => {
  const t = makeApp();
  const customer = await createCustomer(t);
  const invoice = await issueInvoice(t, customer.id, [line("2", "15.00", null, "Window cleaning"), line("1", "5.00", null, "Ladder hire")], {
    memo: "Monthly round",
    po_number: "PO-1",
  });
  const copy = await post(t, `/v1/invoices/${invoice.id}/duplicate`);
  assert.equal(copy.status, 201);
  assert.notEqual(copy.body.id, invoice.id);
  assert.equal(copy.body.status, "draft");
  assert.equal(copy.body.memo, "Monthly round");
  assert.equal(copy.body.po_number, null);
  assert.equal(copy.body.total, invoice.total);
  assert.deepEqual(copy.body.lines.map((l: { description: string }) => l.description), ["Window cleaning", "Ladder hire"]);
  assert.notEqual(copy.body.lines[0].id, invoice.lines[0].id);
});
