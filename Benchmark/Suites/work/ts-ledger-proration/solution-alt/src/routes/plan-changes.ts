import { readJson } from "../http/body.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { readPlanChange } from "../recurring/plan-change.ts";
import { serializeInvoice } from "../serializers/invoice.ts";
import { serializeCreditNote } from "../serializers/credit-note.ts";
import { serializeSchedule } from "../serializers/recurring.ts";
import type { Services } from "../services.ts";

/** `POST /v1/recurring/:id/change_plan`: new lines for a schedule, with the rest of its period prorated. */
export function planChangeRoutes(router: Router, services: Services): void {
  router.post("/v1/recurring/:id/change_plan", (request) => {
    const outcome = services.planChanges.change(request.params.id, readPlanChange(readJson(request)));
    return json(200, {
      object: "plan_change",
      schedule: serializeSchedule(outcome.schedule),
      effective_on: outcome.effectiveOn,
      period: outcome.period,
      invoice: outcome.invoice && serializeInvoice(outcome.invoice, services.invoices.totalsFor(outcome.invoice)),
      credit_note: outcome.creditNote && serializeCreditNote(outcome.creditNote),
    });
  });
}
