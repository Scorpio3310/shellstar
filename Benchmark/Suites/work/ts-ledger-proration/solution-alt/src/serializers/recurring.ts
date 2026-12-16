import type { RecurringSchedule } from "../recurring/schedule.ts";

/** A recurring schedule as the API returns it. */
export function serializeSchedule(schedule: RecurringSchedule): Record<string, unknown> {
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
