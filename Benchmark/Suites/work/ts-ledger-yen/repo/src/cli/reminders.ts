import { isIsoDate, toIsoDate } from "../util/dates.ts";
import { formatMoney } from "../money/format.ts";
import { table, UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger reminders [--as-of DATE] [--full]`: the invoices to chase, with the text of each reminder when asked. */
export async function remindersCommand(context: CliContext, options: { asOf?: string; full?: boolean; send?: boolean }): Promise<number> {
  if (options.asOf !== undefined && !isIsoDate(options.asOf)) throw new UsageError("--as-of must be a date, YYYY-MM-DD");
  const asOf = options.asOf ?? toIsoDate(context.services.deps.clock.now());
  if (options.send) {
    const sent = context.services.reminders.send(asOf);
    await context.store.save();
    for (const { reminder, message } of sent) {
      context.io.out(`${message.id}  ${reminder.level.padEnd(6)}  ${reminder.invoice.number}  ${reminder.customer.email}\n`);
    }
    context.io.out(`${sent.length === 1 ? "1 reminder" : `${sent.length} reminders`} put in the outbox.\n`);
    return 0;
  }
  const reminders = context.services.reminders.due(asOf);
  if (reminders.length === 0) {
    context.io.out(`Nothing overdue on ${asOf}.\n`);
    return 0;
  }
  if (options.full) {
    for (const reminder of reminders) {
      context.io.out(`To: ${reminder.customer.email}\nSubject: ${reminder.subject}\n\n${reminder.text}\n`);
    }
    return 0;
  }
  const rows = reminders.map((reminder) => [
    reminder.invoice.number ?? "",
    reminder.customer.name,
    String(reminder.days_overdue),
    reminder.level,
    formatMoney(reminder.due, reminder.customer.locale),
  ]);
  context.io.out(table(["invoice", "customer", "days", "level", "due"], rows, [2, 4]));
  return 0;
}
