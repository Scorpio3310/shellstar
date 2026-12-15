import { escapeHtml } from "../util/strings.ts";
import { renderInvoiceText } from "./invoice-text.ts";
import { renderInvoiceHtml } from "./invoice-html.ts";
import type { InvoiceView } from "./view.ts";

export interface InvoiceEmail {
  to: string;
  subject: string;
  text: string;
  html: string;
}

/** The email that sends an invoice: the plain-text invoice in the body, the HTML one beside it, and a link to pay. */
export function composeInvoiceEmail(view: InvoiceView, to: string, customerName: string, payUrl: string | null): InvoiceEmail {
  const subject =
    `Invoice ${view.number ?? "(draft)"} from ${view.company.name}: ${view.amountDue}` + (view.due ? ` due ${view.due}` : "");
  const intro = [
    `Hello ${customerName},`,
    "",
    `Please find invoice ${view.number ?? ""} for ${view.amountDue} below.`.replace("  ", " "),
    payUrl ? `You can pay it online: ${payUrl}` : "",
    "",
  ].filter((line, index, all) => line !== "" || all[index - 1] !== "");
  const text = intro.join("\n") + "\n" + renderInvoiceText(view) + `\nThank you,\n${view.company.name}\n`;
  const pay = payUrl ? `<p><a href="${escapeHtml(payUrl)}">Pay ${escapeHtml(view.amountDue)} online</a></p>` : "";
  const html = renderInvoiceHtml(view).replace("<header>", `<p>Hello ${escapeHtml(customerName)},</p>${pay}<header>`);
  return { to, subject, text, html };
}
