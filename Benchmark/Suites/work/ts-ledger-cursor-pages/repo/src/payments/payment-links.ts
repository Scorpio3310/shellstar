import { createHmac, timingSafeEqual } from "node:crypto";
import { ConflictError } from "../util/errors.ts";
import { isPositive } from "../money/money.ts";
import { isPayable } from "../invoices/lifecycle.ts";
import type { InvoiceDetails } from "../invoices/service.ts";
import type { LedgerConfig } from "../config.ts";

/**
 * A link to the payment provider's hosted checkout for what is due on an invoice. The provider takes
 * amounts as whole minor units of the currency, and checks the signature before it shows the page.
 */
export interface PaymentLink {
  url: string;
  invoice: string;
  amount_minor: number;
  currency: string;
}

function signature(secret: string, invoice: string, amountMinor: number, currency: string): string {
  return createHmac("sha256", secret).update(`${invoice}|${amountMinor}|${currency}`).digest("hex");
}

export function paymentLink(details: InvoiceDetails, config: LedgerConfig): PaymentLink {
  const { invoice, totals } = details;
  if (!isPayable(invoice) || invoice.number === null || !isPositive(totals.due)) {
    throw new ConflictError("invoice_not_payable", "Nothing is due on this invoice");
  }
  const amountMinor = totals.due.minor;
  const query = new URLSearchParams({
    invoice: invoice.number,
    amount: String(amountMinor),
    currency: totals.due.currency,
    sig: signature(config.payments.secret, invoice.number, amountMinor, totals.due.currency),
  });
  return {
    url: `${config.payments.baseUrl}/checkout?${query}`,
    invoice: invoice.number,
    amount_minor: amountMinor,
    currency: totals.due.currency,
  };
}

/** Whether a link's signature matches its invoice, amount and currency. The provider does the same. */
export function verifyPaymentLink(url: string, secret: string): boolean {
  const query = new URL(url).searchParams;
  const invoice = query.get("invoice");
  const amount = query.get("amount");
  const currency = query.get("currency");
  const sig = query.get("sig");
  if (!invoice || !amount || !currency || !sig || !/^\d+$/.test(amount)) return false;
  const expected = Buffer.from(signature(secret, invoice, Number(amount), currency), "hex");
  const given = Buffer.from(sig, "hex");
  return expected.length === given.length && timingSafeEqual(expected, given);
}
