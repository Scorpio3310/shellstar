import { readFileSync } from "node:fs";
import { isIsoDate } from "../util/dates.ts";
import { money, toDecimalString } from "../money/money.ts";
import { readPlanChange } from "../recurring/plan-change.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger recurring change ID --lines FILE [--effective-on DATE]`: a plan change, as the API makes it. */
export async function changePlanCommand(context: CliContext, id: string | undefined, file: string | undefined, effectiveOn: string | undefined): Promise<number> {
  if (id === undefined) throw new UsageError("recurring change: which schedule? Give its id");
  if (file === undefined) throw new UsageError("recurring change: --lines FILE is missing");
  if (effectiveOn !== undefined && !isIsoDate(effectiveOn)) throw new UsageError("--effective-on must be a date, YYYY-MM-DD");
  let text: string;
  try {
    text = readFileSync(file, "utf8");
  } catch (error) {
    throw new UsageError(`cannot read ${file}: ${(error as NodeJS.ErrnoException).code ?? error}`);
  }
  let lines: unknown;
  try {
    lines = JSON.parse(text);
  } catch {
    throw new UsageError(`${file} is not JSON`);
  }
  const body: Record<string, unknown> = { lines };
  if (effectiveOn !== undefined) body.effective_on = effectiveOn;
  const outcome = context.services.planChanges.change(id, readPlanChange(body));
  await context.store.save();
  const parts = [outcome.schedule.id];
  if (outcome.invoice) {
    const totals = context.services.invoices.totalsFor(outcome.invoice);
    parts.push(["invoice", outcome.invoice.id, outcome.invoice.status, toDecimalString(totals.total), totals.currency].join(" "));
  } else if (outcome.creditNote) {
    const { number, amount_minor: minor, currency } = outcome.creditNote;
    parts.push(["credit note", number, toDecimalString(money(minor, currency)), currency].join(" "));
  } else {
    parts.push("no proration");
  }
  context.io.out(parts.join("  ") + "\n");
  return 0;
}
