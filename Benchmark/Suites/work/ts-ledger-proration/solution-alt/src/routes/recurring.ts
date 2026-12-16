import { readJson } from "../http/body.ts";
import { optionalDateParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { toIsoDate } from "../util/dates.ts";
import { parseNewSchedule } from "../recurring/service.ts";
import { serializeSchedule } from "../serializers/recurring.ts";
import type { Services } from "../services.ts";

export function recurringRoutes(router: Router, services: Services): void {
  const { recurring } = services;

  router.get("/v1/recurring", () => json(200, { data: recurring.list().map(serializeSchedule) }));
  router.post("/v1/recurring", (request) => json(201, serializeSchedule(recurring.create(parseNewSchedule(readJson(request))))));
  router.get("/v1/recurring/:id", (request) => json(200, serializeSchedule(recurring.get(request.params.id))));
  router.post("/v1/recurring/:id/pause", (request) => json(200, serializeSchedule(recurring.setActive(request.params.id, false))));
  router.post("/v1/recurring/:id/resume", (request) => json(200, serializeSchedule(recurring.setActive(request.params.id, true))));

  /** Makes the invoices due by `as_of` (today when not given). Scheduled jobs call this once a day. */
  router.post("/v1/recurring/run", (request) => {
    const asOf = optionalDateParam(request.query, "as_of") ?? toIsoDate(services.deps.clock.now());
    const results = recurring.run(asOf);
    return json(200, {
      as_of: asOf,
      data: results.map((result) => ({ schedule: result.schedule.id, invoice: result.invoice.id, status: result.invoice.status })),
    });
  });
}
