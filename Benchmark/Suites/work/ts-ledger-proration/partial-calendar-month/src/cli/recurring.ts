import { readFile } from "node:fs/promises";
import { isIsoDate, toIsoDate } from "../util/dates.ts";
import { pluralize } from "../util/strings.ts";
import { money, toDecimalString } from "../money/money.ts";
import { parsePlanChange } from "../recurring/service.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

export interface RecurringOptions {
  asOf?: string;
  id?: string;
  lines?: string;
  effectiveOn?: string;
}

/**
 * `ledger recurring run [--as-of DATE]`: the invoices recurring schedules owe, for a daily cron job.
 * `ledger recurring change ID --lines FILE [--effective-on DATE]`: new lines for a schedule, prorated.
 */
export async function recurringCommand(context: CliContext, sub: string | undefined, options: RecurringOptions): Promise<number> {
  if (sub === "change") return changePlan(context, options);
  if (sub !== "run") throw new UsageError("recurring what? run or change");
  const asOf = options.asOf;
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

async function changePlan(context: CliContext, options: RecurringOptions): Promise<number> {
  if (!options.id) throw new UsageError("recurring change needs a schedule id");
  if (options.lines === undefined) throw new UsageError("recurring change needs --lines FILE");
  if (options.effectiveOn !== undefined && !isIsoDate(options.effectiveOn)) {
    throw new UsageError("--effective-on must be a date, YYYY-MM-DD");
  }
  let lines: unknown;
  try {
    lines = JSON.parse(await readFile(options.lines, "utf8"));
  } catch (error) {
    throw new UsageError(`cannot read the lines in ${options.lines}: ${(error as Error).message}`);
  }
  const change = parsePlanChange(options.effectiveOn === undefined ? { lines } : { lines, effective_on: options.effectiveOn });
  const { recurring, invoices } = context.services;
  const result = recurring.changePlan(options.id, change);
  await context.store.save();
  let what = "no proration";
  if (result.invoice !== null) {
    const total = invoices.totalsFor(result.invoice).total;
    what = `invoice ${result.invoice.id} ${result.invoice.status} ${toDecimalString(total)} ${total.currency}`;
  } else if (result.creditNote !== null) {
    const note = result.creditNote;
    what = `credit note ${note.number} ${toDecimalString(money(note.amount_minor, note.currency))} ${note.currency}`;
  }
  context.io.out(`${result.schedule.id}  ${what}\n`);
  return 0;
}
