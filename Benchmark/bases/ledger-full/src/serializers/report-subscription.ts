import type { ReportSubscription } from "../reports/subscriptions/subscription.ts";
import type { ReportDelivery } from "../reports/subscriptions/delivery.ts";

export function serializeSubscription(subscription: ReportSubscription): Record<string, unknown> {
  return {
    id: subscription.id,
    object: "report_subscription",
    saved_report: subscription.saved_report_id,
    recipients: subscription.recipients,
    frequency: subscription.frequency,
    weekday: subscription.weekday,
    month_day: subscription.month_day,
    format: subscription.format,
    active: subscription.active,
    next_run_on: subscription.next_run_on,
    last_run_on: subscription.last_run_on,
    created_at: subscription.created_at,
    updated_at: subscription.updated_at,
  };
}

/** A delivery; lists leave the body out, since a year's CSV can be large. */
export function serializeDelivery(delivery: ReportDelivery, withBody: boolean): Record<string, unknown> {
  const body: Record<string, unknown> = {
    id: delivery.id,
    object: "report_delivery",
    subscription: delivery.subscription_id,
    saved_report: delivery.saved_report_id,
    report: delivery.report,
    to: delivery.to,
    subject: delivery.subject,
    content_type: delivery.content_type,
    file_name: delivery.file_name,
    size: Buffer.byteLength(delivery.body, "utf8"),
    created_at: delivery.created_at,
  };
  if (withBody) body.body = delivery.body;
  return body;
}
