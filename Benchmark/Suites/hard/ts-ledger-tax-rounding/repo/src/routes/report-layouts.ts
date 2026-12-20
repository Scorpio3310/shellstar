import { readJson } from "../http/body.ts";
import { invalidParameter } from "../http/errors.ts";
import { json, noContent } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import type { Request } from "../http/types.ts";
import { NotFoundError } from "../util/errors.ts";
import { parseScope } from "../preferences/preference.ts";
import type { LayoutScope } from "../preferences/preference.ts";
import { parseLayout } from "../preferences/validation.ts";
import { serializeLayout, serializePreference } from "../serializers/layout.ts";
import type { Services } from "../services.ts";

function scopeOf(request: Request): LayoutScope {
  const scope = parseScope(request.params.scope);
  if (scope === null) throw invalidParameter("scope", "A layout's scope is default or a customer id");
  return scope;
}

/**
 * Column layouts. `scope` is `default` for the account's layout of a report, or a customer's id for theirs.
 * GET gives the layout a run for that scope would use, saved or not; PUT saves one; DELETE removes it.
 */
export function reportLayoutRoutes(router: Router, services: Services): void {
  const { reports, preferences } = services;

  router.get("/v1/reports/:id/layouts", (request) => {
    const definition = reports.definition(request.params.id);
    return json(200, { data: preferences.repo.forReport(definition.id).map(serializePreference) });
  });

  router.get("/v1/reports/:id/layouts/:scope", (request) => {
    const definition = reports.definition(request.params.id);
    const scope = scopeOf(request);
    if (scope.kind === "customer" && !services.customers.repo.find(scope.customerId)) throw new NotFoundError("customer", scope.customerId);
    const saved = preferences.get(definition, scope);
    const layout = reports.layoutFor(definition, scope.kind === "customer" ? scope.customerId : null);
    return json(200, serializeLayout(definition, scope, saved, layout));
  });

  router.add("PUT", "/v1/reports/:id/layouts/:scope", (request) => {
    const definition = reports.definition(request.params.id);
    const scope = scopeOf(request);
    const saved = preferences.save(definition, scope, parseLayout(readJson(request), definition));
    const layout = reports.layoutFor(definition, scope.kind === "customer" ? scope.customerId : null);
    return json(200, serializeLayout(definition, scope, saved, layout));
  });

  router.delete("/v1/reports/:id/layouts/:scope", (request) => {
    const definition = reports.definition(request.params.id);
    const scope = scopeOf(request);
    if (!preferences.reset(definition, scope)) throw new NotFoundError("layout", `${definition.id}/${request.params.scope}`);
    return noContent();
  });
}
