import { pageBody, parsePage } from "../http/pagination.ts";
import { optionalChoice, optionalParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { EVENT_TYPES } from "../events/event.ts";
import type { Services } from "../services.ts";

export function eventRoutes(router: Router, services: Services): void {
  router.get("/v1/events", (request) => {
    const page = parsePage(request.query);
    const result = services.events.list(
      { type: optionalChoice(request.query, "type", EVENT_TYPES), subject: optionalParam(request.query, "subject") },
      page,
    );
    return json(200, pageBody(result.items.map((event) => ({ object: "event", ...event })), page, result.total));
  });
}
