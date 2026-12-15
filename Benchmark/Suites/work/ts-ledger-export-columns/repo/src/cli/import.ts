import { readFile } from "node:fs/promises";
import { importCustomers } from "../import/customers-csv.ts";
import { pluralize } from "../util/strings.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger import customers FILE [--dry-run]`: customers from a CSV file, all or none. */
export async function importCommand(context: CliContext, what: string | undefined, file: string | undefined, dryRun: boolean): Promise<number> {
  if (what !== "customers") throw new UsageError("import what? customers");
  if (!file) throw new UsageError("import customers needs a CSV file");
  let csv: string;
  try {
    csv = await readFile(file, "utf8");
  } catch (error) {
    throw new UsageError(`Can't read ${file}: ${(error as Error).message}`);
  }
  const report = importCustomers(context.services.customers, csv, { dryRun });
  if (report.problems.length > 0) {
    for (const problem of report.problems) context.io.err(`${file}:${problem.line}: ${problem.message}\n`);
    context.io.err(`Nothing imported: ${pluralize(report.problems.length, "problem")}.\n`);
    return 1;
  }
  if (dryRun) {
    context.io.out(`${pluralize(report.rows, "row")} checked; nothing imported (--dry-run).\n`);
    return 0;
  }
  await context.store.save();
  context.io.out(`Imported ${pluralize(report.created, "customer")}` + (report.skipped ? `, skipped ${report.skipped} that existed already` : "") + ".\n");
  return 0;
}
