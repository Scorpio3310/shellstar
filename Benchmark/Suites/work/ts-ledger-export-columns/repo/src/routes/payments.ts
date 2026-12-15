import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { dateRange, optionalParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseNewPayment } from "../payments/service.ts";
import { serializePayment } from "../serializers/payment.ts";
import type { Services } from "../services.ts";

export function paymentRoutes(router: Router, services: Services): void {
  const { payments } = services;

  router.get("/v1/payments", (request) => {
    const page = parsePage(request.query);
    const range = dateRange(request.query);
    const result = payments.list(
      {
        invoiceId: optionalParam(request.query, "invoice"),
        receivedFrom: range.from ?? undefined,
        receivedTo: range.to ?? undefined,
      },
      page,
    );
    return json(200, pageBody(result.items.map(serializePayment), page, result.total));
  });

  router.post("/v1/payments", (request) => json(201, serializePayment(payments.record(parseNewPayment(readJson(request))))));

  router.get("/v1/payments/:id", (request) => json(200, serializePayment(payments.get(request.params.id))));
}
