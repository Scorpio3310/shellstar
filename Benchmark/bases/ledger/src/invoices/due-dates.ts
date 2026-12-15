import { addDays, daysBetween } from "../util/dates.ts";
import type { Invoice } from "./invoice.ts";

export function dueOn(issuedOn: string, paymentTermsDays: number): string {
  return addDays(issuedOn, paymentTermsDays);
}

/** Days past the due date on `asOf`; zero when not yet due or when the invoice is not open. */
export function daysOverdue(invoice: Invoice, asOf: string): number {
  if (invoice.status !== "open" || invoice.due_on === null) return 0;
  return Math.max(0, daysBetween(invoice.due_on, asOf));
}

/** "Net 30", "Due on receipt". */
export function describeTerms(paymentTermsDays: number): string {
  return paymentTermsDays === 0 ? "Due on receipt" : `Net ${paymentTermsDays}`;
}
