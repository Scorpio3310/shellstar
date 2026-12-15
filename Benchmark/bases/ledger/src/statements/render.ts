import { longDate } from "../util/dates.ts";
import { padLeft, padRight, truncate } from "../util/strings.ts";
import { formatMoney } from "../money/format.ts";
import type { Statement } from "./statement.ts";

const LABELS = { invoice: "Invoice", payment: "Payment", credit_note: "Credit note" };

/** The statement as plain text, in the customer's locale, for an email or a printout. */
export function renderStatementText(statement: Statement, companyName: string): string {
  const locale = statement.customer.locale;
  const show = (amount: Statement["opening"]) => formatMoney(amount, locale);
  const out = [
    `${companyName}`,
    `Statement for ${statement.customer.name}`,
    `${longDate(statement.from)} to ${longDate(statement.to)}`,
    "",
    padRight("Date", 13) + padRight("Entry", 28) + padLeft("Amount", 17) + padLeft("Balance", 18),
    "-".repeat(76),
    padRight("", 13) + padRight("Opening balance", 28) + padLeft("", 17) + padLeft(show(statement.opening), 18),
  ];
  for (const entry of statement.entries) {
    out.push(
      padRight(entry.date, 13) +
        padRight(truncate(`${LABELS[entry.kind]} ${entry.reference}`, 27), 28) +
        padLeft(show(entry.amount), 17) +
        padLeft(show(entry.balance), 18),
    );
  }
  out.push("-".repeat(76));
  out.push(padRight("", 13) + padRight("Closing balance", 28) + padLeft("", 17) + padLeft(show(statement.closing), 18));
  out.push("");
  return out.join("\n");
}
