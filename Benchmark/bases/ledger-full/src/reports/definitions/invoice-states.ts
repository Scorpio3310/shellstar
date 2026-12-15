import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { dateOf } from "../../util/dates.ts";
import type { Invoice } from "../../invoices/invoice.ts";
import type { ReportSource } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { AMOUNT_CREDITED, AMOUNT_DUE, AMOUNT_PAID, CURRENCY, INVOICES, TOTAL } from "../columns/common.ts";

/** What an invoice was at the end of a day. "overdue" is an open invoice past its due date. */
export type InvoiceState = "open" | "overdue" | "paid" | "uncollectible" | "void";

export const INVOICE_STATES: readonly InvoiceState[] = ["open", "overdue", "paid", "uncollectible", "void"];

const STATE = column("state", "State", "text", "open (not yet due), overdue, paid, uncollectible or void, on the report's date.");

/**
 * An invoice's state at the end of `asOf`, from its dates and its payments and credit notes up to then,
 * not from its status now: an invoice paid last week was open a month ago.
 */
export function stateOn(source: ReportSource, invoice: Invoice, asOf: string): InvoiceState {
  if (invoice.status === "void" && invoice.voided_at !== null && dateOf(invoice.voided_at) <= asOf) return "void";
  if (source.writtenOffBy(invoice, asOf)) return "uncollectible";
  if (source.amountsOn(invoice.id, asOf).due.minor === 0) return "paid";
  const dueOn = invoice.due_on ?? invoice.issued_on!;
  return dueOn < asOf ? "overdue" : "open";
}

interface Group {
  invoices: number;
  total: Money | null;
  paid: Money | null;
  credited: Money | null;
  due: Money | null;
}

/**
 * Invoices issued by a date, counted by the state they were in at its end, per currency. Void invoices are
 * counted but have no amounts, as in the invoice register; paid and uncollectible ones owe nothing here,
 * since the uncollectible report keeps what is still owed on those.
 */
export const invoiceStates: ReportDefinition = {
  id: "invoice-states",
  title: "Invoices by state",
  description: "How many invoices were open, overdue, paid, written off or void on a date, and for how much.",
  params: ["as_of", "customer", "currency"],
  columns: [STATE.id, CURRENCY.id, INVOICES.id, TOTAL.id, AMOUNT_PAID.id, AMOUNT_DUE.id],
  optional: [AMOUNT_CREDITED.id],
  totals: [INVOICES.id, TOTAL.id, AMOUNT_PAID.id, AMOUNT_DUE.id, AMOUNT_CREDITED.id],
  ownColumns: [STATE],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.issuedInvoices()) {
      if (invoice.issued_on! > params.asOf || !source.matches(invoice, params)) continue;
      const state = stateOn(source, invoice, params.asOf);
      const key = `${invoice.currency}|${state}`;
      const empty = state === "void" ? null : zero(invoice.currency);
      const group = groups.get(key) ?? { invoices: 0, total: empty, paid: empty, credited: empty, due: empty };
      group.invoices += 1;
      if (state !== "void") {
        const amounts = source.amountsOn(invoice.id, params.asOf);
        group.total = add(group.total!, amounts.total);
        group.paid = add(group.paid!, amounts.paid);
        group.credited = add(group.credited!, amounts.credited);
        if (state === "open" || state === "overdue") group.due = add(group.due!, amounts.due);
      }
      groups.set(key, group);
    }
    const rows: ReportRow[] = [];
    const currencies = [...new Set([...groups.keys()].map((key) => key.split("|")[0]))].sort();
    for (const currency of currencies) {
      for (const state of INVOICE_STATES) {
        const group = groups.get(`${currency}|${state}`);
        if (!group) continue;
        rows.push(
          makeRow(invoiceStates, {
            state,
            currency,
            invoices: group.invoices,
            total: group.total,
            amount_paid: group.paid,
            amount_due: group.due,
            amount_credited: group.credited,
          }),
        );
      }
    }
    return rows;
  },
};
