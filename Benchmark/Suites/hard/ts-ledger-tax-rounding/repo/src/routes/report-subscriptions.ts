import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { optionalParam } from "../http/query.ts";
import { json, noContent } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseSubscription } from "../reports/subscriptions/validation.ts";
import { serializeDelivery, serializeSubscription } from "../serializers/report-subscription.ts";
import type { Services } from "../services.ts";

/**
 * Report subscriptions, and the deliveries they make. `POST /v1/report_subscriptions/deliver` does what
 * `ledger report deliver` does, for setups where cron calls the API rather than the command line.
 */
export function reportSubscriptionRoutes(router: Router, services: Services): void {
  const { subscriptions } = services;

  router.get("/v1/report_subscriptions", (request) => {
    const page = parsePage(request.query);
    const result = subscriptions.list({ savedReport: optionalParam(request.query, "saved_report") }, page);
    return json(200, pageBody(result.items.map(serializeSubscription), page, result.total));
  });

  router.post("/v1/report_subscriptions", (request) => json(201, serializeSubscription(subscriptions.create(parseSubscription(readJson(request))))));

  router.post("/v1/report_subscriptions/deliver", () => {
    const made = subscriptions.deliverDue();
    return json(200, { data: made.map((delivery) => serializeDelivery(delivery, false)) });
  });

  router.get("/v1/report_subscriptions/:id", (request) => json(200, serializeSubscription(subscriptions.get(request.params.id))));

  router.patch("/v1/report_subscriptions/:id", (request) => {
    const existing = subscriptions.get(request.params.id);
    const input = parseSubscription(readJson(request), subscriptions.inputOf(existing));
    return json(200, serializeSubscription(subscriptions.update(existing.id, input)));
  });

  router.delete("/v1/report_subscriptions/:id", (request) => {
    subscriptions.delete(request.params.id);
    return noContent();
  });

  router.get("/v1/report_deliveries", (request) => {
    const page = parsePage(request.query);
    const result = subscriptions.deliveries({ subscription: optionalParam(request.query, "subscription") }, page);
    return json(200, pageBody(result.items.map((delivery) => serializeDelivery(delivery, false)), page, result.total));
  });

  router.get("/v1/report_deliveries/:id", (request) => json(200, serializeDelivery(subscriptions.delivery(request.params.id), true)));
}
