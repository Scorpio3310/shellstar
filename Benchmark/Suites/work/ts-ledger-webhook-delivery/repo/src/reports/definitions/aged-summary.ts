import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { ageInDays, bucketFor, BUCKETS } from "../aging.ts";
import type { BucketId } from "../aging.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import {
  AMOUNT_DUE,
  BUCKET_COLUMNS,
  CURRENCY,
  CUSTOMER_EMAIL,
  CUSTOMER_ID,
  CUSTOMER_NAME,
  INVOICES,
  PAYMENT_TERMS_DAYS,
} from "../columns/common.ts";

const OLDEST_DUE_DATE = column("oldest_due_date", "Oldest due", "date", "The due date of the customer's oldest unpaid invoice.");

interface Group {
  customerId: string;
  name: string;
  email: string;
  terms: number;
  currency: string;
  invoices: number;
  buckets: Record<BucketId, Money>;
  due: Money;
  oldest: string | null;
}

/**
 * Aged receivables, one line per customer and currency: what each customer owes on the report's date,
 * spread over the ageing buckets. The detail behind a line is the `aged-receivables` report for that
 * customer. Sorted by customer name.
 */
export const agedReceivablesSummary: ReportDefinition = {
  id: "aged-receivables-summary",
  title: "Aged receivables by customer",
  description: "What each customer owes on a date, by how long it has been overdue.",
  params: ["as_of", "customer", "currency"],
  columns: [CUSTOMER_NAME.id, CURRENCY.id, INVOICES.id, ...BUCKET_COLUMNS, AMOUNT_DUE.id, OLDEST_DUE_DATE.id],
  optional: [CUSTOMER_ID.id, CUSTOMER_EMAIL.id, PAYMENT_TERMS_DAYS.id],
  totals: [INVOICES.id, ...BUCKET_COLUMNS, AMOUNT_DUE.id],
  ownColumns: [OLDEST_DUE_DATE],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.receivables(params)) {
      const customer = source.customer(invoice.customer_id);
      const key = `${customer.id}|${invoice.currency}`;
      let group = groups.get(key);
      if (!group) {
        const buckets = {} as Record<BucketId, Money>;
        for (const bucket of BUCKETS) buckets[bucket.id] = zero(invoice.currency);
        group = {
          customerId: customer.id,
          name: customer.name,
          email: customer.email,
          terms: customer.payment_terms_days,
          currency: invoice.currency,
          invoices: 0,
          buckets,
          due: zero(invoice.currency),
          oldest: null,
        };
        groups.set(key, group);
      }
      const due = source.amountsOn(invoice.id, params.asOf).due;
      const bucket = bucketFor(ageInDays(invoice.due_on, invoice.issued_on!, params.asOf));
      group.invoices += 1;
      group.buckets[bucket.id] = add(group.buckets[bucket.id], due);
      group.due = add(group.due, due);
      const dueOn = invoice.due_on ?? invoice.issued_on!;
      if (group.oldest === null || dueOn < group.oldest) group.oldest = dueOn;
    }
    return [...groups.values()]
      .sort((a, b) => byName(a.name, b.name) || (a.customerId < b.customerId ? -1 : 1) || (a.currency < b.currency ? -1 : 1))
      .map((group) =>
        makeRow(agedReceivablesSummary, {
          customer_name: group.name,
          currency: group.currency,
          invoices: group.invoices,
          ...group.buckets,
          amount_due: group.due,
          oldest_due_date: group.oldest,
          customer_id: group.customerId,
          customer_email: group.email,
          payment_terms_days: group.terms,
        }),
      );
  },
};
