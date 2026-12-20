import { createApp } from "../src/app.ts";
import type { App } from "../src/app.ts";
import { defaultConfig } from "../src/config.ts";
import type { LedgerConfig } from "../src/config.ts";
import { manualClock } from "../src/util/clock.ts";
import type { ManualClock } from "../src/util/clock.ts";
import { sequentialIds } from "../src/util/ids.ts";
import { createMemoryStore } from "../src/store/memory-store.ts";
import type { MemoryStore } from "../src/store/memory-store.ts";

export const API_KEY = "sk_test_4f1d2c";
export const START = "2026-03-02T09:00:00.000Z";

export interface TestApp {
  app: App;
  clock: ManualClock;
  store: MemoryStore;
  config: LedgerConfig;
}

export function testConfig(overrides: Partial<LedgerConfig> = {}): LedgerConfig {
  const config = defaultConfig();
  return {
    ...config,
    apiKeys: [API_KEY],
    company: { name: "Brightside Studio", email: "billing@brightside.example", address: ["12 Mill Lane", "Leeds LS1 5AB"], tax_id: "GB123456789" },
    payments: { baseUrl: "https://pay.test", secret: "test-secret" },
    ...overrides,
  };
}

export function makeApp(options: { now?: string; config?: Partial<LedgerConfig> } = {}): TestApp {
  const clock = manualClock(options.now ?? START);
  const store = createMemoryStore();
  const config = testConfig(options.config);
  const app = createApp({ store, clock, ids: sequentialIds(), config });
  return { app, clock, store, config };
}

export interface Reply {
  status: number;
  headers: Record<string, string>;
  text: string;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  body: any;
}

export async function call(t: TestApp, method: string, url: string, body?: unknown, headers: Record<string, string> = {}): Promise<Reply> {
  const response = await t.app.handle({
    method,
    url,
    headers: { authorization: `Bearer ${API_KEY}`, "content-type": "application/json", ...headers },
    body: body === undefined ? "" : typeof body === "string" ? body : JSON.stringify(body),
  });
  let parsed: unknown = null;
  if ((response.headers["content-type"] ?? "").startsWith("application/json")) parsed = JSON.parse(response.body);
  return { status: response.status, headers: response.headers, text: response.body, body: parsed };
}

export const get = (t: TestApp, url: string) => call(t, "GET", url);
export const post = (t: TestApp, url: string, body: unknown = {}) => call(t, "POST", url, body);
export const patch = (t: TestApp, url: string, body: unknown) => call(t, "PATCH", url, body);
export const del = (t: TestApp, url: string) => call(t, "DELETE", url);

export async function expectOk(reply: Promise<Reply> | Reply, status = 200): Promise<Reply> {
  const done = await reply;
  if (done.status !== status) throw new Error(`expected ${status}, got ${done.status}: ${done.text}`);
  return done;
}

let customerCount = 0;

export async function createCustomer(t: TestApp, fields: Record<string, unknown> = {}) {
  customerCount += 1;
  const reply = await expectOk(
    post(t, "/v1/customers", { name: `Customer ${customerCount}`, email: `c${customerCount}@example.com`, currency: "USD", ...fields }),
    201,
  );
  return reply.body;
}

export async function createTaxRate(t: TestApp, percent: string, name = `Tax ${percent}%`) {
  return (await expectOk(post(t, "/v1/tax_rates", { name, percent }), 201)).body;
}

export interface LineInput {
  description?: string;
  quantity: string;
  unit_price?: string;
  tax_rate?: string | null;
  product?: string;
}

export function line(quantity: string, unitPrice: string, taxRate: string | null = null, description = "Work"): LineInput {
  return { description, quantity, unit_price: unitPrice, tax_rate: taxRate };
}

export async function createDraft(t: TestApp, customer: string, lines: LineInput[], extra: Record<string, unknown> = {}) {
  const body = { customer, lines: lines.map((l) => ("product" in l ? l : { description: "Work", ...l })), ...extra };
  return (await expectOk(post(t, "/v1/invoices", body), 201)).body;
}

/** A draft, finalized: the invoice as a customer receives it. */
export async function issueInvoice(t: TestApp, customer: string, lines: LineInput[], extra: Record<string, unknown> = {}) {
  const draft = await createDraft(t, customer, lines, extra);
  return (await expectOk(post(t, `/v1/invoices/${draft.id}/finalize`))).body;
}

export async function recordPayment(t: TestApp, invoice: string, amount: string, extra: Record<string, unknown> = {}) {
  return post(t, "/v1/payments", { invoice, amount, method: "bank_transfer", ...extra });
}
