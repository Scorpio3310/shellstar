import { padLeft, padRight, truncate } from "../util/strings.ts";
import type { InvoiceView } from "./view.ts";

const WIDTH = 76;
const COLUMNS = { description: 34, quantity: 8, unitPrice: 16, amount: 18 };

function row(description: string, quantity: string, unitPrice: string, amount: string): string {
  return (
    padRight(truncate(description, COLUMNS.description), COLUMNS.description) +
    padLeft(quantity, COLUMNS.quantity) +
    padLeft(unitPrice, COLUMNS.unitPrice) +
    padLeft(amount, COLUMNS.amount)
  );
}

/** The invoice as plain text, for the body of an email and for terminals: 76 columns, amounts right-aligned. */
export function renderInvoiceText(view: InvoiceView): string {
  const out: string[] = [];
  const heading = view.number ? `${view.title} ${view.number}` : view.title;
  out.push(padRight(view.company.name, WIDTH - heading.length) + heading);
  out.push(view.company.email);
  for (const line of view.company.address) out.push(line);
  if (view.company.tax_id) out.push(`Tax ID: ${view.company.tax_id}`);
  out.push("");
  view.billTo.forEach((line, index) => out.push((index === 0 ? "Bill to:  " : "          ") + line));
  out.push("");
  if (view.issued) out.push(`Issued:   ${view.issued}`);
  if (view.due) out.push(`Due:      ${view.due} (${view.terms})`);
  if (view.poNumber) out.push(`PO:       ${view.poNumber}`);
  out.push("");
  out.push(row("Description", "Qty", "Unit price", "Amount"));
  out.push("-".repeat(WIDTH));
  for (const line of view.lines) {
    out.push(row(line.description, line.quantity, line.unitPrice, line.amount));
    if (line.tax) out.push("  " + line.tax);
  }
  out.push("-".repeat(WIDTH));
  for (const total of view.totals) {
    out.push(padLeft(total.label, WIDTH - COLUMNS.amount) + padLeft(total.amount, COLUMNS.amount));
  }
  if (view.memo) {
    out.push("");
    out.push(view.memo);
  }
  out.push("");
  return out.join("\n");
}
