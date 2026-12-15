import { longDate } from "../util/dates.ts";
import { pluralize } from "../util/strings.ts";
import { formatMoney } from "../money/format.ts";
import { isPositive } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { daysOverdue } from "../invoices/due-dates.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { Customer } from "../customers/customer.ts";
import type { Deps } from "../deps.ts";
import { toIsoInstant } from "../util/dates.ts";
import { escapeHtml } from "../util/strings.ts";
import { EventLog } from "../events/log.ts";
import type { OutboxMessage } from "../render/outbox-message.ts";
import { reminderLevel } from "./schedule.ts";
import type { ReminderLevel } from "./schedule.ts";

export interface Reminder {
  invoice: Invoice;
  customer: Customer;
  days_overdue: number;
  level: ReminderLevel;
  due: Money;
  subject: string;
  text: string;
}

const OPENINGS: Record<ReminderLevel, string> = {
  gentle: "This is a friendly reminder that the invoice below is now past its due date.",
  firm: "Our records show that the invoice below is still unpaid. Please arrange payment as soon as possible.",
  final: "This is a final notice. Unless we receive payment within 7 days, the invoice will be passed to collections.",
};

export function reminderText(customer: Customer, invoice: Invoice, due: Money, days: number, level: ReminderLevel, company: string): string {
  const amount = formatMoney(due, customer.locale);
  return [
    `Hello ${customer.name},`,
    "",
    OPENINGS[level],
    "",
    `  Invoice:     ${invoice.number}`,
    `  Due date:    ${longDate(invoice.due_on!)} (${pluralize(days, "day")} ago)`,
    `  Amount due:  ${amount}`,
    "",
    "If you have already paid, please ignore this message.",
    "",
    company,
    "",
  ].join("\n");
}

export interface SentReminder {
  reminder: Reminder;
  message: OutboxMessage;
}

export class ReminderService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly #events: EventLog;

  constructor(deps: Deps, invoices: InvoiceService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.#events = new EventLog(deps);
  }

  /** The reminder levels already sent for an invoice. */
  sentLevels(invoiceId: string): Set<ReminderLevel> {
    const levels = new Set<ReminderLevel>();
    for (const event of this.#deps.store.events.all()) {
      if (event.type === "invoice.reminded" && event.subject === invoiceId) levels.add(event.data.level as ReminderLevel);
    }
    return levels;
  }

  /**
   * Puts a reminder in the outbox for every overdue invoice that has not had one at its current level, so
   * that a customer gets at most one gentle, one firm and one final reminder however often this runs.
   */
  send(asOf: string): SentReminder[] {
    const sent: SentReminder[] = [];
    for (const reminder of this.due(asOf)) {
      if (this.sentLevels(reminder.invoice.id).has(reminder.level)) continue;
      const message: OutboxMessage = {
        id: this.#deps.ids.next("msg"),
        invoice_id: reminder.invoice.id,
        to: reminder.customer.email,
        subject: reminder.subject,
        text: reminder.text,
        html: `<!doctype html><html><body><pre style="font-family: inherit">${escapeHtml(reminder.text)}</pre></body></html>`,
        created_at: toIsoInstant(this.#deps.clock.now()),
      };
      this.#deps.store.outbox.insert(message);
      this.#events.record("invoice.reminded", reminder.invoice.id, { level: reminder.level, message: message.id, days_overdue: reminder.days_overdue });
      sent.push({ reminder, message });
    }
    return sent;
  }

  /** Every open invoice that is overdue on `asOf` and still has something to pay, the longest overdue first. */
  due(asOf: string): Reminder[] {
    const reminders: Reminder[] = [];
    for (const invoice of this.#invoices.repo.overdue(asOf)) {
      const details = this.#invoices.details(invoice.id);
      const days = daysOverdue(invoice, asOf);
      const level = reminderLevel(days);
      if (level === null || !isPositive(details.totals.due)) continue;
      const amount = formatMoney(details.totals.due, details.customer.locale);
      reminders.push({
        invoice,
        customer: details.customer,
        days_overdue: days,
        level,
        due: details.totals.due,
        subject: `${level === "final" ? "Final notice" : "Reminder"}: invoice ${invoice.number}, ${amount} overdue`,
        text: reminderText(details.customer, invoice, details.totals.due, days, level, this.#deps.config.company.name),
      });
    }
    return reminders;
  }
}
