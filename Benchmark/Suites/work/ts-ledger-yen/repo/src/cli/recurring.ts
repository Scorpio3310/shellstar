import { isIsoDate, toIsoDate } from "../util/dates.ts";
import { pluralize } from "../util/strings.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger recurring run [--as-of DATE]`: the invoices recurring schedules owe, for a daily cron job. */
export async function recurringCommand(context: CliContext, sub: string | undefined, asOf: string | undefined): Promise<number> {
  if (sub !== "run") throw new UsageError("recurring what? run");
  if (asOf !== undefined && !isIsoDate(asOf)) throw new UsageError("--as-of must be a date, YYYY-MM-DD");
  const date = asOf ?? toIsoDate(context.services.deps.clock.now());
  const results = context.services.recurring.run(date);
  await context.store.save();
  for (const result of results) {
    context.io.out(`${result.schedule.id}  ${result.invoice.id}  ${result.invoice.number ?? "(draft)"}\n`);
  }
  context.io.err(`${pluralize(results.length, "invoice")} made for ${date}.\n`);
  return 0;
}
