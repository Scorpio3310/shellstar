import { writeFile } from "node:fs/promises";
import { isIsoDate } from "../util/dates.ts";
import { exportInvoicesCsv } from "../export/invoices-csv.ts";
import { exportPaymentsCsv } from "../export/payments-csv.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

export interface ExportOptions {
  what: string | undefined;
  from?: string;
  to?: string;
  out?: string;
}

/** `ledger export invoices|payments [--from DATE] [--to DATE] [--out FILE]`: CSV to a file or to standard output. */
export async function exportCommand(context: CliContext, options: ExportOptions): Promise<number> {
  for (const [name, value] of [["--from", options.from], ["--to", options.to]] as const) {
    if (value !== undefined && !isIsoDate(value)) throw new UsageError(`${name} must be a date, YYYY-MM-DD`);
  }
  const range = { from: options.from ?? null, to: options.to ?? null };
  const { services } = context;
  let csv: string;
  if (options.what === "invoices") csv = exportInvoicesCsv(services.invoices, range);
  else if (options.what === "payments") csv = exportPaymentsCsv(services.payments, services.invoices, range);
  else throw new UsageError("export what? invoices or payments");
  if (options.out) {
    await writeFile(options.out, csv, "utf8");
    context.io.err(`Wrote ${options.out}\n`);
  } else {
    context.io.out(csv);
  }
  return 0;
}
