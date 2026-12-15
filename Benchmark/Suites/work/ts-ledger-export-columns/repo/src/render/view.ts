import { longDate } from "../util/dates.ts";
import { formatMoney, formatQuantity, formatUnitPrice } from "../money/format.ts";
import { isZero } from "../money/money.ts";
import { describeRate } from "../tax/tax.ts";
import { describeTerms } from "../invoices/due-dates.ts";
import type { InvoiceDetails } from "../invoices/service.ts";
import type { CompanyDetails } from "../config.ts";

export interface LineView {
  description: string;
  quantity: string;
  unitPrice: string;
  amount: string;
  tax: string | null;
}

export interface TotalView {
  label: string;
  amount: string;
}

/**
 * An invoice as the customer sees it: every amount already formatted in the customer's locale, every
 * date spelled out. The text, HTML and email renderers only lay this out.
 */
export interface InvoiceView {
  title: string;
  number: string | null;
  status: string;
  issued: string | null;
  due: string | null;
  terms: string;
  poNumber: string | null;
  memo: string | null;
  company: CompanyDetails;
  billTo: string[];
  lines: LineView[];
  totals: TotalView[];
  amountDue: string;
}

function addressLines(details: InvoiceDetails): string[] {
  const { customer } = details;
  const lines = [customer.name, customer.email];
  if (customer.address) {
    const a = customer.address;
    lines.push(a.line1);
    if (a.line2) lines.push(a.line2);
    lines.push(`${a.postal_code} ${a.city}`, a.country);
  }
  if (customer.tax_id) lines.push(`Tax ID: ${customer.tax_id}`);
  return lines;
}

export function invoiceView(details: InvoiceDetails, company: CompanyDetails): InvoiceView {
  const { invoice, customer, totals } = details;
  const locale = customer.locale;
  const show = (amount: Parameters<typeof formatMoney>[0]) => formatMoney(amount, locale);
  const lines = invoice.lines.map((line, index): LineView => {
    const computed = totals.lines[index];
    return {
      description: line.description,
      quantity: formatQuantity(line.quantity, locale),
      unitPrice: formatUnitPrice(line.unit_price, invoice.currency, locale),
      amount: show(computed.net),
      tax: computed.rate ? describeRate(computed.rate) : null,
    };
  });
  const rows: TotalView[] = [{ label: "Subtotal", amount: show(totals.subtotal) }];
  for (const entry of totals.taxSummary) rows.push({ label: describeRate(entry.rate), amount: show(entry.tax) });
  if (customer.tax_exempt) rows.push({ label: "Tax (exempt)", amount: show(totals.tax) });
  rows.push({ label: "Total", amount: show(totals.total) });
  if (!isZero(totals.credited)) rows.push({ label: "Credited", amount: show(totals.credited) });
  if (!isZero(totals.paid)) rows.push({ label: "Paid", amount: show(totals.paid) });
  rows.push({ label: "Amount due", amount: show(totals.due) });
  return {
    title: invoice.status === "draft" ? "DRAFT INVOICE" : "INVOICE",
    number: invoice.number,
    status: invoice.status,
    issued: invoice.issued_on ? longDate(invoice.issued_on) : null,
    due: invoice.due_on ? longDate(invoice.due_on) : null,
    terms: describeTerms(customer.payment_terms_days),
    poNumber: invoice.po_number,
    memo: invoice.memo,
    company,
    billTo: addressLines(details),
    lines,
    totals: rows,
    amountDue: show(totals.due),
  };
}
