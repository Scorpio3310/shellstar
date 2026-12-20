import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { booleanParam, optionalParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseCustomerChanges, parseNewCustomer } from "../customers/validation.ts";
import { serializeCustomer } from "../serializers/customer.ts";
import { sum, toDecimalString } from "../money/money.ts";
import { dateRange } from "../http/query.ts";
import { invalidParameter } from "../http/errors.ts";
import { text } from "../http/response.ts";
import { buildStatement } from "../statements/statement.ts";
import { renderStatementText } from "../statements/render.ts";
import type { Services } from "../services.ts";

export function customerRoutes(router: Router, services: Services): void {
  const { customers, invoices } = services;

  router.get("/v1/customers", (request) => {
    const page = parsePage(request.query);
    const result = customers.list(
      { email: optionalParam(request.query, "email"), includeArchived: booleanParam(request.query, "include_archived") },
      page,
    );
    return json(200, pageBody(result.items.map(serializeCustomer), page, result.total));
  });

  router.post("/v1/customers", (request) => json(201, serializeCustomer(customers.create(parseNewCustomer(readJson(request))))));

  router.get("/v1/customers/:id", (request) => json(200, serializeCustomer(customers.get(request.params.id))));

  router.patch("/v1/customers/:id", (request) =>
    json(200, serializeCustomer(customers.update(request.params.id, parseCustomerChanges(readJson(request))))),
  );

  router.post("/v1/customers/:id/archive", (request) => json(200, serializeCustomer(customers.archive(request.params.id))));

  /** What the customer owes over all open and uncollectible invoices. */
  router.get("/v1/customers/:id/balance", (request) => {
    const customer = customers.get(request.params.id);
    const owing = invoices.repo
      .matching({ customerId: customer.id })
      .filter((invoice) => invoice.status === "open" || invoice.status === "uncollectible");
    const balance = sum(owing.map((invoice) => invoices.totalsFor(invoice).due), customer.currency);
    return json(200, {
      object: "balance",
      customer: customer.id,
      currency: customer.currency,
      amount_due: toDecimalString(balance),
      open_invoices: owing.length,
    });
  });

  /** The customer's account over a period: `from` and `to` are required; `format=text` gives the printable one. */
  router.get("/v1/customers/:id/statement", (request) => {
    const customer = customers.get(request.params.id);
    const range = dateRange(request.query);
    if (range.from === null) throw invalidParameter("from", "from is required");
    if (range.to === null) throw invalidParameter("to", "to is required");
    const statement = buildStatement(invoices, customer, range.from, range.to);
    if (request.query.get("format") === "text") return text(200, renderStatementText(statement, services.deps.config.company.name));
    return json(200, {
      object: "statement",
      customer: customer.id,
      currency: customer.currency,
      from: statement.from,
      to: statement.to,
      opening_balance: toDecimalString(statement.opening),
      closing_balance: toDecimalString(statement.closing),
      entries: statement.entries.map((entry) => ({
        date: entry.date,
        kind: entry.kind,
        reference: entry.reference,
        amount: toDecimalString(entry.amount),
        balance: toDecimalString(entry.balance),
      })),
    });
  });
}
