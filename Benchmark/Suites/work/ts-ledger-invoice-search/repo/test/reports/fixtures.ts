import { call, createCustomer, expectOk, get, makeApp, post } from "../helpers.ts";
import type { Reply, TestApp } from "../helpers.ts";

/** The day the reports in the tests are run on, unless a test says otherwise. */
export const AS_OF = "2026-03-31";

export interface Quarter {
  t: TestApp;
  harbour: string;
  atlas: string;
  lumiere: string;
  vat: string;
  espresso: string;
  /** Invoice ids by number, INV-2026-0001 … INV-2026-0008. */
  invoices: Record<string, string>;
}

export function at(t: TestApp, date: string): void {
  t.clock.set(`${date}T09:00:00.000Z`);
}

async function issue(t: TestApp, customer: string, lines: unknown[], extra: Record<string, unknown> = {}): Promise<{ id: string; number: string }> {
  const draft = (await expectOk(post(t, "/v1/invoices", { customer, lines, ...extra }), 201)).body;
  const issued = (await expectOk(post(t, `/v1/invoices/${draft.id}/finalize`))).body;
  return { id: issued.id, number: issued.number };
}

/**
 * The first quarter of 2026 at Brightside Studio, with something for every report:
 *
 *   INV-2026-0001  Harbour Coffee  GBP  2026-01-05  2 × 150.00 + VAT = 360.00, PO-77, unpaid
 *   INV-2026-0002  Café Lumière    EUR  2026-01-20  1 espresso service 100.00 + VAT = 120.00, uncollectible on 03-25
 *   INV-2026-0003  Atlas Freight   GBP  2026-02-10  400.00 + VAT = 480.00, 80.00 paid by cheque on 03-26
 *   INV-2026-0004  Harbour Coffee  GBP  2026-02-10  3 × 10.00, no tax = 30.00, 10.00 paid by transfer on 02-10
 *   INV-2026-0005  Atlas Freight   GBP  2026-02-15  1 espresso service 90.00 + VAT = 108.00, paid by card on 02-20
 *   INV-2026-0006  Harbour Coffee  GBP  2026-03-01  200.00 + VAT = 240.00, 40.00 credited on 03-03
 *   INV-2026-0007  Atlas Freight   GBP  2026-03-05  10.00, void
 *   INV-2026-0008  Café Lumière    EUR  2026-03-20  2 espresso services = 240.00
 *
 * Harbour has 14 days to pay, the others 30. Two recurring schedules start in April: Harbour's monthly
 * retainer of 500.00 and Atlas's quarterly 3 espresso services.
 */
export async function seedQuarter(): Promise<Quarter> {
  const t = makeApp({ now: "2026-01-05T09:00:00.000Z" });
  const harbour = (await createCustomer(t, { name: "Harbour Coffee", email: "ap@harbour.example", currency: "GBP", payment_terms_days: 14 })).id;
  const atlas = (await createCustomer(t, { name: "Atlas Freight", email: "accounts@atlas.example", currency: "GBP", payment_terms_days: 30 })).id;
  const lumiere = (await createCustomer(t, { name: "Café Lumière", email: "compta@lumiere.example", currency: "EUR", payment_terms_days: 30 })).id;
  const vat = (await expectOk(post(t, "/v1/tax_rates", { name: "VAT 20%", percent: "20", country: "GB" }), 201)).body.id;
  const espresso = (
    await expectOk(
      post(t, "/v1/products", { name: "Espresso machine service", unit_label: "visit", prices: { GBP: "90.00", EUR: "100.00" }, tax_rate: vat }),
      201,
    )
  ).body.id;
  const invoices: Record<string, string> = {};
  const keep = (invoice: { id: string; number: string }) => {
    invoices[invoice.number] = invoice.id;
    return invoice.id;
  };

  keep(await issue(t, harbour, [{ description: "Barista training", quantity: "2", unit_price: "150.00", tax_rate: vat }], { po_number: "PO-77" }));
  at(t, "2026-01-20");
  const lumiereFirst = keep(await issue(t, lumiere, [{ product: espresso, quantity: "1" }]));
  at(t, "2026-02-10");
  const atlasBig = keep(await issue(t, atlas, [{ description: "Fleet coffee stations", quantity: "1", unit_price: "400.00", tax_rate: vat }]));
  const harbourSmall = keep(await issue(t, harbour, [{ description: "Descaling tablets", quantity: "3", unit_price: "10.00" }]));
  await expectOk(post(t, "/v1/payments", { invoice: harbourSmall, amount: "10.00", method: "bank_transfer", reference: "BACS 2291", received_on: "2026-02-10" }), 201);
  at(t, "2026-02-15");
  const atlasService = keep(await issue(t, atlas, [{ product: espresso, quantity: "1" }]));
  at(t, "2026-02-20");
  await expectOk(post(t, "/v1/payments", { invoice: atlasService, amount: "108.00", method: "card", reference: "ch_8812", received_on: "2026-02-20" }), 201);
  at(t, "2026-03-01");
  const harbourMarch = keep(await issue(t, harbour, [{ description: "Grinder repair", quantity: "1", unit_price: "200.00", tax_rate: vat }]));
  at(t, "2026-03-03");
  await expectOk(post(t, "/v1/credit_notes", { invoice: harbourMarch, amount: "40.00", reason: "Short delivery" }), 201);
  at(t, "2026-03-05");
  const mistake = keep(await issue(t, atlas, [{ description: "Typo", quantity: "1", unit_price: "10.00" }]));
  await expectOk(post(t, `/v1/invoices/${mistake}/void`));
  at(t, "2026-03-20");
  keep(await issue(t, lumiere, [{ product: espresso, quantity: "2" }]));
  at(t, "2026-03-25");
  await expectOk(post(t, `/v1/invoices/${lumiereFirst}/mark_uncollectible`));
  at(t, "2026-03-26");
  await expectOk(post(t, "/v1/payments", { invoice: atlasBig, amount: "80.00", method: "cheque", reference: "000418", received_on: "2026-03-26" }), 201);
  await expectOk(
    post(t, "/v1/recurring", {
      customer: harbour,
      lines: [{ description: "Monthly retainer", quantity: "1", unit_price: "500.00", tax_rate: vat }],
      interval: "monthly",
      start_on: "2026-04-01",
    }),
    201,
  );
  await expectOk(post(t, "/v1/recurring", { customer: atlas, lines: [{ product: espresso, quantity: "3" }], interval: "quarterly", start_on: "2026-04-15" }), 201);
  at(t, AS_OF);
  return { t, harbour, atlas, lumiere, vat, espresso, invoices };
}

/** A report as JSON, which must come back 200. */
export async function report(t: TestApp, id: string, query: Record<string, string> = {}): Promise<Reply> {
  const search = new URLSearchParams(query).toString();
  return expectOk(get(t, `/v1/reports/${id}${search === "" ? "" : `?${search}`}`));
}

/** A report's rows as JSON objects keyed by column id. */
export async function rows(t: TestApp, id: string, query: Record<string, string> = {}): Promise<Record<string, unknown>[]> {
  return (await report(t, id, query)).body.rows;
}

/** Saves a column layout: `default` for the account's, or a customer's id. */
export async function putLayout(t: TestApp, id: string, scope: string, layout: { columns?: string[]; hidden?: string[] }): Promise<Reply> {
  return expectOk(call(t, "PUT", `/v1/reports/${id}/layouts/${scope}`, layout));
}

/** A report's CSV, split into lines without their CRLF. */
export async function csvLines(t: TestApp, id: string, query: Record<string, string> = {}): Promise<string[]> {
  const reply = await report(t, id, { ...query, format: "csv" });
  return reply.text.split("\r\n").filter((line) => line !== "");
}
