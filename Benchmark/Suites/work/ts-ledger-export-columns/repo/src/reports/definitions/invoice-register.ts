import { inRange } from "../../util/dates.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import {
  AMOUNT_CREDITED,
  AMOUNT_DUE,
  AMOUNT_PAID,
  CURRENCY,
  CUSTOMER_ID,
  CUSTOMER_NAME,
  DUE_DATE,
  INVOICE_NUMBER,
  ISSUED_ON,
  PO_NUMBER,
  STATUS,
  SUBTOTAL,
  TAX,
  TOTAL,
} from "../columns/common.ts";

const MEMO = column("memo", "Memo", "text", "The note printed on the invoice.");

/**
 * The invoice register: every invoice issued in a period, void ones included, in number order. What an
 * auditor asks for first; the numbers must run without gaps, and a void invoice keeps its number. A void
 * invoice's amounts are left empty, so that the totals are what was really invoiced.
 */
export const invoiceRegister: ReportDefinition = {
  id: "invoice-register",
  title: "Invoice register",
  description: "Every invoice issued over a period, void ones included, in number order.",
  params: ["period", "customer", "currency"],
  columns: [INVOICE_NUMBER.id, ISSUED_ON.id, CUSTOMER_NAME.id, CURRENCY.id, STATUS.id, SUBTOTAL.id, TAX.id, TOTAL.id],
  optional: [CUSTOMER_ID.id, PO_NUMBER.id, DUE_DATE.id, AMOUNT_PAID.id, AMOUNT_CREDITED.id, AMOUNT_DUE.id, MEMO.id],
  totals: [SUBTOTAL.id, TAX.id, TOTAL.id, AMOUNT_PAID.id, AMOUNT_CREDITED.id, AMOUNT_DUE.id],
  ownColumns: [MEMO],
  rows(source, params): ReportRow[] {
    return source
      .issuedInvoices()
      .filter((invoice) => inRange(invoice.issued_on!, params.from, params.to))
      .filter((invoice) => source.matches(invoice, params))
      .sort((a, b) => ((a.number ?? "") < (b.number ?? "") ? -1 : (a.number ?? "") > (b.number ?? "") ? 1 : 0))
      .map((invoice) => {
        const customer = source.customer(invoice.customer_id);
        const totals = source.details(invoice.id).totals;
        const counted = invoice.status !== "void";
        return makeRow(invoiceRegister, {
          invoice_number: invoice.number,
          issued_on: invoice.issued_on,
          customer_name: customer.name,
          currency: invoice.currency,
          status: invoice.status,
          subtotal: counted ? totals.subtotal : null,
          tax: counted ? totals.tax : null,
          total: counted ? totals.total : null,
          customer_id: customer.id,
          po_number: invoice.po_number,
          due_date: invoice.due_on,
          amount_paid: counted ? totals.paid : null,
          amount_credited: counted ? totals.credited : null,
          amount_due: counted ? totals.due : null,
          memo: invoice.memo,
        });
      });
  },
};
