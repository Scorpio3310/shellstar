import { escapeHtml } from "../util/strings.ts";
import type { InvoiceView } from "./view.ts";

const STYLE = [
  "body{font-family:-apple-system,Helvetica,Arial,sans-serif;color:#222;max-width:720px;margin:2em auto}",
  "table{width:100%;border-collapse:collapse}",
  "th,td{padding:6px 8px;border-bottom:1px solid #ddd;text-align:left}",
  "td.n,th.n{text-align:right;white-space:nowrap}",
  "tfoot td{border:none}",
  ".due td{font-weight:bold;border-top:2px solid #222}",
].join("");

/** The invoice as a standalone HTML page. Every value from a record is escaped. */
export function renderInvoiceHtml(view: InvoiceView): string {
  const e = escapeHtml;
  const heading = view.number ? `${view.title} ${view.number}` : view.title;
  const meta = [
    view.issued ? `<p>Issued: ${e(view.issued)}</p>` : "",
    view.due ? `<p>Due: ${e(view.due)} (${e(view.terms)})</p>` : "",
    view.poNumber ? `<p>PO: ${e(view.poNumber)}</p>` : "",
  ].join("");
  const lines = view.lines
    .map(
      (line) =>
        `<tr><td>${e(line.description)}${line.tax ? `<br><small>${e(line.tax)}</small>` : ""}</td>` +
        `<td class="n">${e(line.quantity)}</td><td class="n">${e(line.unitPrice)}</td><td class="n">${e(line.amount)}</td></tr>`,
    )
    .join("");
  const totals = view.totals
    .map(
      (total) =>
        `<tr${total.label === "Amount due" ? ' class="due"' : ""}><td colspan="3" class="n">${e(total.label)}</td>` +
        `<td class="n">${e(total.amount)}</td></tr>`,
    )
    .join("");
  return [
    "<!doctype html>",
    `<html><head><meta charset="utf-8"><title>${e(heading)}</title><style>${STYLE}</style></head><body>`,
    `<header><h1>${e(heading)}</h1><p>${e(view.company.name)}<br>${e(view.company.email)}</p></header>`,
    `<section><h2>Bill to</h2><p>${view.billTo.map(e).join("<br>")}</p>${meta}</section>`,
    `<table><thead><tr><th>Description</th><th class="n">Qty</th><th class="n">Unit price</th><th class="n">Amount</th></tr></thead>`,
    `<tbody>${lines}</tbody><tfoot>${totals}</tfoot></table>`,
    view.memo ? `<p>${e(view.memo)}</p>` : "",
    "</body></html>",
    "",
  ].join("\n");
}
