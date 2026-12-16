import { parseArgs } from "node:util";
import { ConfigError } from "../config.ts";
import { ConflictError, NotFoundError, ValidationError } from "../util/errors.ts";
import { openContext } from "./context.ts";
import type { ContextOptions } from "./context.ts";
import { UsageError } from "./io.ts";
import type { Io } from "./io.ts";
import { exportCommand } from "./export.ts";
import { listInvoices, showInvoice } from "./invoices.ts";
import { remindersCommand } from "./reminders.ts";
import { seedCommand } from "./seed.ts";
import { serveCommand } from "./serve.ts";
import { importCommand } from "./import.ts";
import { recurringCommand } from "./recurring.ts";
import { statementCommand } from "./statement.ts";
import { webhooksCommand } from "./webhooks.ts";
import { reportCommand } from "./report.ts";

export const USAGE = `usage: ledger <command> [options]

commands:
  serve [--port N]                                  run the HTTP API
  export invoices|payments [--from D] [--to D] [--out FILE]
                                                    CSV of issued invoices or of payments
  invoices list [--status S] [--customer ID] [--query Q] [--limit N]
                                                    invoices, newest first; Q searches as the API's q
  invoices show ID|NUMBER [--html]                  an invoice as the customer sees it
  reminders [--as-of D] [--full] [--send]           overdue invoices to chase; --send queues the emails
  statement CUSTOMER --from D --to D                a customer's account over a period
  report list                                       the reports there are
  report columns REPORT                             a report's columns, default and optional
  report layout REPORT [--customer ID] [--columns A,B] [--hidden C] [--reset]
                                                    show or set the account's or a customer's columns
  report REPORT [--as-of D] [--from D] [--to D] [--customer ID] [--currency X]
         [--format text|csv|json|html] [--delimiter comma|semicolon|tab] [--bom] [--out FILE]
                                                    run a report
  report saved [ID] [--format F] [--out FILE]       list saved reports, or run one
  report deliver                                    make the deliveries of the subscriptions that are due
  recurring run [--as-of D]                         make the invoices recurring schedules owe
  import customers FILE [--dry-run]                 customers from a CSV file, all or none
  webhooks deliver|list                             send the webhook deliveries that are due
  seed                                              demo data for an empty data file

options for every command:
  --config FILE    settings file (also LEDGER_CONFIG)
`;

const OPTIONS = {
  config: { type: "string" },
  port: { type: "string" },
  from: { type: "string" },
  to: { type: "string" },
  out: { type: "string" },
  status: { type: "string" },
  customer: { type: "string" },
  limit: { type: "string" },
  query: { type: "string" },
  html: { type: "boolean" },
  "as-of": { type: "string" },
  full: { type: "boolean" },
  send: { type: "boolean" },
  "dry-run": { type: "boolean" },
  currency: { type: "string" },
  format: { type: "string" },
  columns: { type: "string" },
  hidden: { type: "string" },
  reset: { type: "boolean" },
  delimiter: { type: "string" },
  bom: { type: "boolean" },
  help: { type: "boolean", short: "h" },
} as const;

function parse(argv: readonly string[]) {
  try {
    return parseArgs({ args: [...argv], options: OPTIONS, allowPositionals: true, strict: true });
  } catch (error) {
    return error as Error;
  }
}

/** Runs one command and gives its exit status: 0 done, 1 failed, 2 used wrongly. */
export async function runCli(argv: readonly string[], io: Io, options: ContextOptions = {}): Promise<number> {
  const parsed = parse(argv);
  if (parsed instanceof Error) {
    io.err(`ledger: ${parsed.message}\n\n${USAGE}`);
    return 2;
  }
  const { values, positionals } = parsed;
  const [command, sub, third] = positionals;
  if (values.help || command === undefined || command === "help") {
    io.out(USAGE);
    return command === undefined && !values.help ? 2 : 0;
  }
  try {
    const context = await openContext(io, { ...options, configFile: values.config ?? options.configFile });
    switch (command) {
      case "serve":
        return await serveCommand(context, { port: values.port });
      case "export":
        return await exportCommand(context, { what: sub, from: values.from, to: values.to, out: values.out });
      case "invoices":
        if (sub === "list") {
          return await listInvoices(context, { status: values.status, customer: values.customer, limit: values.limit, query: values.query });
        }
        if (sub === "show") return await showInvoice(context, third, values.html ?? false);
        throw new UsageError("invoices what? list or show");
      case "reminders":
        return await remindersCommand(context, { asOf: values["as-of"], full: values.full, send: values.send });
      case "statement":
        return await statementCommand(context, sub, values.from, values.to);
      case "recurring":
        return await recurringCommand(context, sub, values["as-of"]);
      case "import":
        return await importCommand(context, sub, third, values["dry-run"] ?? false);
      case "webhooks":
        return await webhooksCommand(context, sub, options.send);
      case "report":
        return await reportCommand(context, sub, third, {
          asOf: values["as-of"],
          from: values.from,
          to: values.to,
          customer: values.customer,
          currency: values.currency,
          format: values.format,
          out: values.out,
          columns: values.columns,
          hidden: values.hidden,
          reset: values.reset,
          delimiter: values.delimiter,
          bom: values.bom,
        });
      case "seed":
        return await seedCommand(context);
      default:
        throw new UsageError(`Unknown command: ${command}`);
    }
  } catch (error) {
    if (error instanceof UsageError) {
      io.err(`ledger: ${error.message}\n`);
      return 2;
    }
    if (error instanceof ConfigError || error instanceof ValidationError || error instanceof ConflictError || error instanceof NotFoundError) {
      io.err(`ledger: ${error.message}\n`);
      return 1;
    }
    throw error;
  }
}
