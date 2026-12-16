import { readJson } from "../http/body.ts";
import { optionalDateParam } from "../http/query.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { toIsoDate } from "../util/dates.ts";
import { parseNewSchedule, parsePlanChange } from "../recurring/service.ts";
import { serializeInvoice } from "../serializers/invoice.ts";
import { serializeCreditNote } from "../serializers/credit-note.ts";
import type { RecurringSchedule } from "../recurring/schedule.ts";
import type { Services } from "../services.ts";

function serializeSchedule(schedule: RecurringSchedule): Record<string, unknown> {
  return {
    id: schedule.id,
    object: "recurring_schedule",
    customer: schedule.customer_id,
    interval: schedule.interval,
    next_run_on: schedule.next_run_on,
    end_on: schedule.end_on,
    auto_finalize: schedule.auto_finalize,
    active: schedule.active,
    last_invoice: schedule.last_invoice_id,
    memo: schedule.memo,
    lines: schedule.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unit_price,
      tax_rate: line.tax_rate_id,
      product: line.product_id ?? null,
    })),
    created_at: schedule.created_at,
  };
}

export function recurringRoutes(router: Router, services: Services): void {
  const { recurring } = services;

  router.get("/v1/recurring", () => json(200, { data: recurring.list().map(serializeSchedule) }));
  router.post("/v1/recurring", (request) => json(201, serializeSchedule(recurring.create(parseNewSchedule(readJson(request))))));
  router.get("/v1/recurring/:id", (request) => json(200, serializeSchedule(recurring.get(request.params.id))));
  router.post("/v1/recurring/:id/pause", (request) => json(200, serializeSchedule(recurring.setActive(request.params.id, false))));
  router.post("/v1/recurring/:id/resume", (request) => json(200, serializeSchedule(recurring.setActive(request.params.id, true))));

  /** New lines for a schedule, prorated over what is left of the period it last invoiced. */
  router.post("/v1/recurring/:id/change_plan", (request) => {
    const result = recurring.changePlan(request.params.id, parsePlanChange(readJson(request)));
    return json(200, {
      object: "plan_change",
      schedule: serializeSchedule(result.schedule),
      effective_on: result.effective_on,
      period: result.period,
      invoice: result.invoice === null ? null : serializeInvoice(result.invoice, services.invoices.totalsFor(result.invoice)),
      credit_note: result.creditNote === null ? null : serializeCreditNote(result.creditNote),
    });
  });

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
