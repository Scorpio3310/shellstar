import { toDecimalString } from "../money/money.ts";
import type { Reminder } from "../reminders/service.ts";

export function serializeReminder(reminder: Reminder): Record<string, unknown> {
  return {
    object: "reminder",
    invoice: reminder.invoice.id,
    number: reminder.invoice.number,
    customer: reminder.customer.id,
    email: reminder.customer.email,
    days_overdue: reminder.days_overdue,
    level: reminder.level,
    amount_due: toDecimalString(reminder.due),
    currency: reminder.due.currency,
    subject: reminder.subject,
    text: reminder.text,
  };
}
