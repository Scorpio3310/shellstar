import { isIsoDate } from "../util/dates.ts";
import { buildStatement } from "../statements/statement.ts";
import { renderStatementText } from "../statements/render.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger statement CUSTOMER --from DATE --to DATE`: a customer's account over a period. */
export async function statementCommand(context: CliContext, customerId: string | undefined, from: string | undefined, to: string | undefined): Promise<number> {
  if (!customerId) throw new UsageError("statement needs a customer id");
  if (!from || !isIsoDate(from)) throw new UsageError("--from must be a date, YYYY-MM-DD");
  if (!to || !isIsoDate(to)) throw new UsageError("--to must be a date, YYYY-MM-DD");
  if (from > to) throw new UsageError("--from must not be after --to");
  const customer = context.services.customers.repo.find(customerId);
  if (!customer) throw new UsageError(`No such customer: ${customerId}`);
  const statement = buildStatement(context.services.invoices, customer, from, to);
  context.io.out(renderStatementText(statement, context.config.company.name));
  return 0;
}
