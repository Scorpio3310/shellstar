import { optionalDateParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { toIsoDate } from "../util/dates.ts";
import { serializeReminder } from "../serializers/reminder.ts";
import type { Services } from "../services.ts";

export function reminderRoutes(router: Router, services: Services): void {
  router.get("/v1/reminders", (request) => {
    const asOf = optionalDateParam(request.query, "as_of") ?? toIsoDate(services.deps.clock.now());
    return json(200, { as_of: asOf, data: services.reminders.due(asOf).map(serializeReminder) });
  });

  router.post("/v1/reminders/send", (request) => {
    const asOf = optionalDateParam(request.query, "as_of") ?? toIsoDate(services.deps.clock.now());
    const sent = services.reminders.send(asOf);
    return json(200, {
      as_of: asOf,
      data: sent.map(({ reminder, message }) => ({ ...serializeReminder(reminder), message: message.id })),
    });
  });
}
