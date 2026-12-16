import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { optionalChoice } from "../http/query.ts";
import { json, noContent } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseEndpointChanges, parseNewEndpoint } from "../webhooks/service.ts";
import { serializeDelivery, serializeEndpoint } from "../serializers/webhook.ts";
import type { Services } from "../services.ts";

const STATUSES = ["pending", "succeeded", "failed"] as const;

export function webhookRoutes(router: Router, services: Services): void {
  const { webhooks } = services;

  router.get("/v1/webhook_endpoints", () => json(200, { data: webhooks.list().map((endpoint) => serializeEndpoint(endpoint)) }));

  router.post("/v1/webhook_endpoints", (request) =>
    json(201, serializeEndpoint(webhooks.create(parseNewEndpoint(readJson(request))), true)),
  );

  router.get("/v1/webhook_endpoints/:id", (request) => json(200, serializeEndpoint(webhooks.get(request.params.id))));

  router.patch("/v1/webhook_endpoints/:id", (request) =>
    json(200, serializeEndpoint(webhooks.update(request.params.id, parseEndpointChanges(readJson(request))))),
  );

  router.delete("/v1/webhook_endpoints/:id", (request) => {
    webhooks.delete(request.params.id);
    return noContent();
  });

  router.post("/v1/webhook_endpoints/:id/roll_secret", (request) =>
    json(200, serializeEndpoint(webhooks.rollSecret(request.params.id), true)),
  );

  router.get("/v1/webhook_endpoints/:id/deliveries", (request) => {
    webhooks.get(request.params.id);
    const page = parsePage(request.query);
    const result = webhooks.deliveries(
      { endpointId: request.params.id, status: optionalChoice(request.query, "status", STATUSES) },
      page,
    );
    return json(200, pageBody(result.items.map(serializeDelivery), page, result.total));
  });

  router.get("/v1/webhook_deliveries/:id", (request) => json(200, serializeDelivery(webhooks.delivery(request.params.id))));

  router.post("/v1/webhook_deliveries/:id/redeliver", (request) =>
    json(200, serializeDelivery(webhooks.redeliver(request.params.id))),
  );
}
