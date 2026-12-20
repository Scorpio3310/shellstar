import { dateOf } from "../util/dates.ts";
import { add, money, negate, subtract, sum, zero } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Customer } from "../customers/customer.ts";
import { isIssued } from "../credit-notes/credit-note.ts";

export type EntryKind = "invoice" | "payment" | "credit_note";

export interface StatementEntry {
  date: string;
  kind: EntryKind;
  reference: string;
  /** Positive for what the customer was charged, negative for what they paid or were credited. */
  amount: Money;
  balance: Money;
}

export interface Statement {
  customer: Customer;
  from: string;
  to: string;
  opening: Money;
  entries: StatementEntry[];
  closing: Money;
}

const ORDER: Record<EntryKind, number> = { invoice: 0, credit_note: 1, payment: 2 };

/**
 * A customer's account over a period, as a bank statement shows it: what they owed at the start, every
 * invoice, payment and credit note in date order with the running balance, and what they owe at the end.
 * Drafts and void invoices are left out; they were never owed. Void credit notes are left out likewise.
 */
export function buildStatement(invoices: InvoiceService, customer: Customer, from: string, to: string): Statement {
  const all: Omit<StatementEntry, "balance">[] = [];
  for (const invoice of invoices.repo.matching({ customerId: customer.id })) {
    if (invoice.status === "draft" || invoice.status === "void") continue;
    const details = invoices.details(invoice.id);
    all.push({ date: invoice.issued_on!, kind: "invoice", reference: invoice.number!, amount: details.totals.total });
    for (const payment of details.payments) {
      all.push({
        date: payment.received_on,
        kind: "payment",
        reference: payment.reference ?? payment.id,
        amount: negate(money(payment.amount_minor, payment.currency)),
      });
    }
    for (const note of details.creditNotes.filter(isIssued)) {
      all.push({ date: dateOf(note.created_at), kind: "credit_note", reference: note.number, amount: negate(money(note.amount_minor, note.currency)) });
    }
  }
  all.sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : ORDER[a.kind] - ORDER[b.kind] || (a.reference < b.reference ? -1 : 1)));
  const opening = sum(all.filter((entry) => entry.date < from).map((entry) => entry.amount), customer.currency);
  let balance = opening;
  const entries: StatementEntry[] = [];
  for (const entry of all) {
    if (entry.date < from || entry.date > to) continue;
    balance = add(balance, entry.amount);
    entries.push({ ...entry, balance });
  }
  return { customer, from, to, opening, entries, closing: balance };
}

/** What changed over the period: charges less payments and credits. */
export function movement(statement: Statement): Money {
  return subtract(statement.closing, statement.opening);
}

export function isEmpty(statement: Statement): boolean {
  return statement.entries.length === 0 && statement.opening.minor === zero(statement.customer.currency).minor;
}
