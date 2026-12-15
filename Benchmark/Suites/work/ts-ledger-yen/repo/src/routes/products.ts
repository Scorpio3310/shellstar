import { readJson } from "../http/body.ts";
import { pageBody, parsePage } from "../http/pagination.ts";
import { booleanParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { parseNewProduct, parseProductChanges } from "../products/service.ts";
import { serializeProduct } from "../serializers/product.ts";
import type { Services } from "../services.ts";

export function productRoutes(router: Router, services: Services): void {
  const { products } = services;

  router.get("/v1/products", (request) => {
    const page = parsePage(request.query);
    const result = products.list(booleanParam(request.query, "include_inactive"), page);
    return json(200, pageBody(result.items.map(serializeProduct), page, result.total));
  });

  router.post("/v1/products", (request) => json(201, serializeProduct(products.create(parseNewProduct(readJson(request))))));

  router.get("/v1/products/:id", (request) => json(200, serializeProduct(products.get(request.params.id))));

  router.patch("/v1/products/:id", (request) =>
    json(200, serializeProduct(products.update(request.params.id, parseProductChanges(readJson(request))))),
  );
}
