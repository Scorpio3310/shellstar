import { authenticate } from "./http/auth.ts";
import { ApiError, errorBody, toResponse } from "./http/errors.ts";
import { requestId } from "./http/request-id.ts";
import { idempotencyKey, remember, replay } from "./http/idempotency.ts";
import { RateLimiter } from "./http/rate-limit.ts";
import { json, withHeader } from "./http/response.ts";
import { Router } from "./http/router.ts";
import type { RawRequest, Request, Response } from "./http/types.ts";
import { createServices } from "./services.ts";
import type { Services } from "./services.ts";
import type { Deps } from "./deps.ts";
import { customerRoutes } from "./routes/customers.ts";
import { invoiceRoutes } from "./routes/invoices.ts";
import { paymentRoutes } from "./routes/payments.ts";
import { creditNoteRoutes } from "./routes/credit-notes.ts";
import { taxRateRoutes } from "./routes/tax-rates.ts";
import { exportRoutes } from "./routes/exports.ts";
import { reminderRoutes } from "./routes/reminders.ts";
import { healthRoutes } from "./routes/health.ts";
import { eventRoutes } from "./routes/events.ts";
import { recurringRoutes } from "./routes/recurring.ts";
import { productRoutes } from "./routes/products.ts";
import { webhookRoutes } from "./routes/webhooks.ts";
import { reportRoutes } from "./routes/reports.ts";
import { reportLayoutRoutes } from "./routes/report-layouts.ts";
import { savedReportRoutes } from "./routes/saved-reports.ts";
import { reportSubscriptionRoutes } from "./routes/report-subscriptions.ts";
import { dashboardRoutes } from "./routes/dashboard.ts";

export interface App {
  handle(request: RawRequest): Promise<Response>;
  readonly services: Services;
}

export interface AppOptions {
  /** Where unexpected errors are logged. Silent by default, so that tests stay quiet. */
  log?: (message: string) => void;
}

function headersOf(raw: RawRequest["headers"]): Record<string, string> {
  const headers: Record<string, string> = {};
  for (const [name, value] of Object.entries(raw ?? {})) {
    if (value === undefined) continue;
    headers[name.toLowerCase()] = Array.isArray(value) ? value.join(", ") : value;
  }
  return headers;
}

export function buildRouter(services: Services): Router {
  const router = new Router();
  healthRoutes(router);
  customerRoutes(router, services);
  taxRateRoutes(router, services);
  productRoutes(router, services);
  invoiceRoutes(router, services);
  paymentRoutes(router, services);
  creditNoteRoutes(router, services);
  exportRoutes(router, services);
  reminderRoutes(router, services);
  recurringRoutes(router, services);
  eventRoutes(router, services);
  webhookRoutes(router, services);
  reportRoutes(router, services);
  reportLayoutRoutes(router, services);
  savedReportRoutes(router, services);
  reportSubscriptionRoutes(router, services);
  dashboardRoutes(router, services);
  return router;
}

/**
 * The HTTP API as a function from request to response. Everything under /v1 needs an API key. A request
 * that changes something is saved to the store before its response goes out.
 */
export function createApp(deps: Deps, options: AppOptions = {}): App {
  const services = createServices(deps);
  const router = buildRouter(services);
  const log = options.log ?? (() => {});
  const limiter = new RateLimiter(deps.config.rateLimitPerMinute, deps.clock);

  async function dispatch(raw: RawRequest, headers: Record<string, string>, id: string): Promise<Response> {
    let url: URL;
    try {
      url = new URL(raw.url, "http://ledger.local");
    } catch {
      throw new ApiError(400, "invalid_request", "The request's URL cannot be read");
    }
    const request: Request = {
      method: raw.method.toUpperCase(),
      path: url.pathname,
      query: url.searchParams,
      headers,
      body: raw.body ?? "",
      params: {},
      requestId: id,
    };
    if (request.path.startsWith("/v1/") || request.path === "/v1") {
      authenticate(request, deps.config.apiKeys);
      const decision = limiter.take(request.headers["authorization"] ?? "");
      if (!decision.allowed) {
        return json(429, errorBody("rate_limited", "Too many requests; slow down and retry"), { "retry-after": String(decision.retryAfter) });
      }
    }
    const match = router.match(request.method, request.path);
    if (match.kind === "none") {
      return json(404, errorBody("not_found", `No route for ${request.method} ${request.path}`));
    }
    if (match.kind === "wrong-method") {
      return json(405, errorBody("method_not_allowed", `Use ${match.allowed.join(" or ")}`), { allow: match.allowed.join(", ") });
    }
    request.params = match.params;
    const key = idempotencyKey(request);
    if (key !== null) {
      const replayed = replay(deps.store, request, key, deps.clock.now());
      if (replayed) return replayed;
    }
    const response = await match.handler(request);
    if (request.method !== "GET" && response.status < 400) {
      if (key !== null) remember(deps.store, request, key, response, deps.clock.now());
      await deps.store.save();
    }
    return response;
  }

  return {
    services,
    async handle(raw: RawRequest): Promise<Response> {
      const headers = headersOf(raw.headers);
      const id = requestId(headers);
      let response: Response;
      try {
        response = await dispatch(raw, headers, id);
      } catch (error) {
        response = toResponse(error, log);
      }
      return withHeader(response, "x-request-id", id);
    },
  };
}
