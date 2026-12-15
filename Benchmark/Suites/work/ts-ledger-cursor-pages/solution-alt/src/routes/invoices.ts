import { ApiError, invalidParameter } from "../http/errors.ts";
import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { optionalChoice, optionalParam } from "../http/query.ts";
import type { InvoiceKey } from "../store/invoices-repo.ts";
import { json, noContent, text } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import type { Request } from "../http/types.ts";
import { INVOICE_STATUSES } from "../invoices/invoice.ts";
import { parseInvoiceChanges, parseLine, parseNewInvoice } from "../invoices/validation.ts";
import { planInstalments } from "../invoices/instalments.ts";
import { paymentLink } from "../payments/payment-links.ts";
import { invoiceView } from "../render/view.ts";
import { renderInvoiceText } from "../render/invoice-text.ts";
import { renderInvoiceHtml } from "../render/invoice-html.ts";
import { composeInvoiceEmail } from "../render/email.ts";
import { serializeInvoice } from "../serializers/invoice.ts";
import { toDecimalString, isPositive } from "../money/money.ts";
import { toIsoInstant } from "../util/dates.ts";
import { ConflictError } from "../util/errors.ts";
import type { Services } from "../services.ts";

const LIMIT_MESSAGE = "limit must be a whole number from 1 to 100";

function readLimit(query: URLSearchParams): number {
  const raw = query.get("limit");
  if (raw === null) return 20;
  const limit = /^[0-9]{1,3}$/.test(raw) ? Number(raw) : NaN;
  if (!(limit >= 1 && limit <= 100)) throw invalidParameter("limit", LIMIT_MESSAGE);
  return limit;
}

/** A cursor is the last invoice's creation time and id, hex-encoded so that clients treat it as a token. */
function writeCursor(invoice: InvoiceKey): string {
  return Buffer.from(`${invoice.created_at}|${invoice.id}`, "utf8").toString("hex");
}

function readCursor(text: string): InvoiceKey {
  const refuse = () => new ApiError(400, "invalid_cursor", "That cursor was not made by this API", "cursor");
  if (!/^(?:[0-9a-f]{2})+$/.test(text)) throw refuse();
  const [createdAt, id, ...rest] = Buffer.from(text, "hex").toString("utf8").split("|");
  if (rest.length > 0 || id === undefined || !/^inv_\w+$/.test(id) || Number.isNaN(Date.parse(createdAt)) || !createdAt.endsWith("Z")) {
    throw refuse();
  }
  return { created_at: createdAt, id };
}

export function invoiceRoutes(router: Router, services: Services): void {
  const { invoices, deps } = services;

  const show = (id: string) => {
    const details = invoices.details(id);
    return serializeInvoice(details.invoice, details.totals);
  };

  router.get("/v1/invoices", (request: Request) => {
    const status = optionalChoice(request.query, "status", INVOICE_STATUSES);
    const customerId = optionalParam(request.query, "customer");
    const legacy = request.query.has("page") || request.query.has("per_page");
    if (legacy) {
      const page = parsePage(request.query);
      const result = invoices.list({ status, customerId }, page);
      const data = result.items.map((invoice) => serializeInvoice(invoice, invoices.totalsFor(invoice)));
      return json(200, pageBody(data, page, result.total), { Deprecation: "true" });
    }
    const limit = readLimit(request.query);
    const cursor = request.query.get("cursor");
    const after = cursor === null || cursor === "" ? null : readCursor(cursor);
    const { items, more } = invoices.repo.after({ status, customerId }, after, limit);
    return json(200, {
      data: items.map((invoice) => serializeInvoice(invoice, invoices.totalsFor(invoice))),
      next_cursor: more ? writeCursor(items[items.length - 1]) : null,
    });
  });

  router.post("/v1/invoices", (request) => {
    const invoice = invoices.create(parseNewInvoice(readJson(request)));
    return json(201, show(invoice.id));
  });

  router.get("/v1/invoices/:id", (request) => json(200, show(request.params.id)));

  router.patch("/v1/invoices/:id", (request) => {
    invoices.update(request.params.id, parseInvoiceChanges(readJson(request)));
    return json(200, show(request.params.id));
  });

  router.delete("/v1/invoices/:id", (request) => {
    invoices.deleteDraft(request.params.id);
    return noContent();
  });

  router.post("/v1/invoices/:id/lines", (request) => {
    invoices.addLine(request.params.id, parseLine(readJson(request)));
    return json(201, show(request.params.id));
  });

  router.delete("/v1/invoices/:id/lines/:line", (request) => {
    invoices.removeLine(request.params.id, request.params.line);
    return json(200, show(request.params.id));
  });

  router.post("/v1/invoices/:id/finalize", (request) => {
    invoices.finalize(request.params.id);
    return json(200, show(request.params.id));
  });

  router.post("/v1/invoices/:id/void", (request) => {
    invoices.void(request.params.id);
    return json(200, show(request.params.id));
  });

  router.post("/v1/invoices/:id/mark_uncollectible", (request) => {
    invoices.markUncollectible(request.params.id);
    return json(200, show(request.params.id));
  });

  router.post("/v1/invoices/:id/payment_link", (request) => {
    const link = paymentLink(invoices.details(request.params.id), deps.config);
    return json(200, { object: "payment_link", ...link });
  });

  router.get("/v1/invoices/:id/render", (request) => {
    const format = optionalChoice(request.query, "format", ["text", "html"] as const) ?? "text";
    const view = invoiceView(invoices.details(request.params.id), deps.config.company);
    return format === "html"
      ? text(200, renderInvoiceHtml(view), "text/html; charset=utf-8")
      : text(200, renderInvoiceText(view));
  });

  router.post("/v1/invoices/:id/duplicate", (request) => {
    const copy = invoices.duplicate(request.params.id);
    return json(201, serializeInvoice(copy, invoices.totalsFor(copy)));
  });

  router.post("/v1/invoices/:id/send", (request) => {
    const details = invoices.details(request.params.id);
    if (details.invoice.status === "draft" || details.invoice.status === "void") {
      throw new ConflictError("invalid_state", `A ${details.invoice.status} invoice cannot be sent`);
    }
    const payUrl = isPositive(details.totals.due) ? paymentLink(details, deps.config).url : null;
    const email = composeInvoiceEmail(invoiceView(details, deps.config.company), details.customer.email, details.customer.name, payUrl);
    const message = {
      id: deps.ids.next("msg"),
      invoice_id: details.invoice.id,
      ...email,
      created_at: toIsoInstant(deps.clock.now()),
    };
    deps.store.outbox.insert(message);
    services.events.record("invoice.sent", details.invoice.id, { message: message.id, to: message.to });
    return json(201, { id: message.id, object: "email", invoice: message.invoice_id, to: message.to, subject: message.subject });
  });

  router.get("/v1/invoices/:id/instalments", (request) => {
    const details = invoices.details(request.params.id);
    const count = Number(optionalParam(request.query, "count") ?? "3");
    const interval = Number(optionalParam(request.query, "interval_days") ?? "30");
    if (!Number.isInteger(count) || count < 1 || count > 24) throw invalidParameter("count", "count must be a whole number from 1 to 24");
    if (!Number.isInteger(interval) || interval < 1 || interval > 365) {
      throw invalidParameter("interval_days", "interval_days must be a whole number from 1 to 365");
    }
    if (details.invoice.due_on === null) throw new ApiError(409, "invalid_state", "Only issued invoices can be split into instalments");
    const plan = planInstalments(details.totals.due, count, details.invoice.due_on, interval);
    return json(200, {
      object: "instalment_plan",
      invoice: details.invoice.id,
      currency: details.totals.due.currency,
      data: plan.map((instalment) => ({
        number: instalment.number,
        due_on: instalment.due_on,
        amount: toDecimalString(instalment.amount),
      })),
    });
  });

  router.get("/v1/outbox/:id", (request) => {
    const message = deps.store.outbox.get(request.params.id);
    if (!message) throw new ApiError(404, "not_found", `No such message: ${request.params.id}`);
    return json(200, { object: "email", ...message });
  });
}
