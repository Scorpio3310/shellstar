import { toDecimalString } from "../money/money.ts";
import { isStatus } from "../invoices/invoice.ts";
import { invoiceView } from "../render/view.ts";
import { renderInvoiceText } from "../render/invoice-text.ts";
import { renderInvoiceHtml } from "../render/invoice-html.ts";
import { table, UsageError } from "./io.ts";
import { paginate } from "../store/page.ts";
import { compileQuery, InvalidQuery, serviceQueryContext } from "../invoices/query.ts";
import type { CliContext } from "./context.ts";

export async function listInvoices(context: CliContext, options: { status?: string; customer?: string; limit?: string; query?: string }): Promise<number> {
  if (options.status !== undefined && !isStatus(options.status)) throw new UsageError(`Unknown status: ${options.status}`);
  const limit = options.limit === undefined ? 50 : Number(options.limit);
  if (!Number.isInteger(limit) || limit < 1) throw new UsageError("--limit must be a whole number above zero");
  const { invoices } = context.services;
  const filter = { status: options.status !== undefined && isStatus(options.status) ? options.status : undefined, customerId: options.customer };
  let result;
  if (options.query === undefined || options.query.trim() === "") {
    result = invoices.list(filter, { offset: 0, limit });
  } else {
    let test;
    try {
      test = compileQuery(options.query, serviceQueryContext(context.services));
    } catch (error) {
      if (error instanceof InvalidQuery) throw new UsageError(`bad --query at position ${error.at}: ${error.message}`);
      throw error;
    }
    result = paginate(invoices.repo.matching(filter).filter(test), { offset: 0, limit });
  }
  const rows = result.items.map((invoice) => {
    const totals = invoices.totalsFor(invoice);
    return [invoice.number ?? "(draft)", invoice.status, invoice.customer_id, invoice.issued_on ?? "", invoice.currency, toDecimalString(totals.total), toDecimalString(totals.due)];
  });
  context.io.out(table(["number", "status", "customer", "issued", "cur", "total", "due"], rows, [5, 6]));
  if (result.total > result.items.length) context.io.err(`(${result.items.length} of ${result.total}; use --limit to see more)\n`);
  return 0;
}

export async function showInvoice(context: CliContext, reference: string | undefined, html: boolean): Promise<number> {
  if (!reference) throw new UsageError("invoices show needs an invoice id or number");
  const { invoices } = context.services;
  const invoice = invoices.repo.find(reference) ?? invoices.repo.findByNumber(reference);
  if (!invoice) throw new UsageError(`No such invoice: ${reference}`);
  const view = invoiceView(invoices.details(invoice.id), context.config.company);
  context.io.out(html ? renderInvoiceHtml(view) : renderInvoiceText(view));
  return 0;
}
