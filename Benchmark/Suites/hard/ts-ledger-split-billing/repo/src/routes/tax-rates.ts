import { readJson } from "../http/body.ts";
import { booleanParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseNewTaxRate, parseTaxRateChanges } from "../tax/service.ts";
import { serializeTaxRate } from "../serializers/tax-rate.ts";
import type { Services } from "../services.ts";

export function taxRateRoutes(router: Router, services: Services): void {
  const { taxRates } = services;

  router.get("/v1/tax_rates", (request) =>
    json(200, { data: taxRates.list(booleanParam(request.query, "include_inactive")).map(serializeTaxRate) }),
  );

  router.post("/v1/tax_rates", (request) => json(201, serializeTaxRate(taxRates.create(parseNewTaxRate(readJson(request))))));

  router.get("/v1/tax_rates/:id", (request) => json(200, serializeTaxRate(taxRates.get(request.params.id))));

  router.patch("/v1/tax_rates/:id", (request) =>
    json(200, serializeTaxRate(taxRates.update(request.params.id, parseTaxRateChanges(readJson(request))))),
  );
}
