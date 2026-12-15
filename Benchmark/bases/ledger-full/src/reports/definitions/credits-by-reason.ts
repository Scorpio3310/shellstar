import { add, money, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { percentOf } from "../ratios.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY } from "../columns/common.ts";
import { CREDIT_AMOUNT, REASON } from "./credit-notes.ts";

const CREDIT_NOTES = column("credit_notes", "Credit notes", "count", "How many credit notes the row counts.");
const SHARE_OF_CREDITS = column("share_of_credits", "Share", "percent", "The row's part of everything credited in the currency over the period.");

/** Reasons are grouped without regard to case or surrounding spaces; the first spelling seen names the group. */
export function reasonKey(reason: string): string {
  return reason.trim().replace(/\s+/g, " ").toLowerCase();
}

interface Group {
  reason: string;
  currency: string;
  notes: number;
  amount: Money;
}

/**
 * Credit notes over a period grouped by their reason, to see what goes wrong most: per currency, the
 * largest amount first.
 */
export const creditsByReason: ReportDefinition = {
  id: "credits-by-reason",
  title: "Credits by reason",
  description: "Credit notes issued over a period, grouped by their reason.",
  params: ["period", "customer", "currency"],
  columns: [REASON.id, CURRENCY.id, CREDIT_NOTES.id, CREDIT_AMOUNT.id],
  optional: [SHARE_OF_CREDITS.id],
  totals: [CREDIT_NOTES.id, CREDIT_AMOUNT.id],
  ownColumns: [CREDIT_NOTES, SHARE_OF_CREDITS],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    const credited = new Map<string, Money>();
    for (const note of source.creditNotesIssuedIn(params)) {
      const amount = money(note.amount_minor, note.currency);
      const key = `${note.currency}|${reasonKey(note.reason)}`;
      const group = groups.get(key) ?? { reason: note.reason.trim().replace(/\s+/g, " ") || "(none)", currency: note.currency, notes: 0, amount: zero(note.currency) };
      group.notes += 1;
      group.amount = add(group.amount, amount);
      groups.set(key, group);
      credited.set(note.currency, add(credited.get(note.currency) ?? zero(note.currency), amount));
    }
    return [...groups.values()]
      .sort((a, b) => (a.currency !== b.currency ? (a.currency < b.currency ? -1 : 1) : b.amount.minor - a.amount.minor || byName(a.reason, b.reason)))
      .map((group) =>
        makeRow(creditsByReason, {
          reason: group.reason,
          currency: group.currency,
          credit_notes: group.notes,
          credit_amount: group.amount,
          share_of_credits: percentOf(group.amount.minor, credited.get(group.currency)!.minor),
        }),
      );
  },
};
