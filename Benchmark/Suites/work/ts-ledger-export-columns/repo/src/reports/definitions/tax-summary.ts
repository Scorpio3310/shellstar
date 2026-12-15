import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, INVOICES, TAX, TAX_RATE_NAME } from "../columns/common.ts";

const TAX_RATE_ID = column("tax_rate_id", "Tax rate ID", "text", "The tax rate's id; empty for lines without tax.");
const PERCENT = column("percent", "Rate", "percent", "The rate, 20 for 20%.");
const COUNTRY = column("country", "Country", "text", "The country the rate is for, if it says.");
const TAXABLE = column("taxable", "Taxable", "amount", "The net amount of the lines taxed at the rate.");

export const NO_TAX = "(no tax)";

interface Group {
  rateId: string | null;
  name: string;
  percent: string;
  country: string | null;
  currency: string;
  invoices: Set<string>;
  taxable: Money;
  tax: Money;
}

/**
 * Tax over a period, for the tax return: the net amount and the tax of the lines of invoices issued in it,
 * per tax rate and currency. Lines without a rate, and every line of a tax-exempt customer, are one group,
 * "(no tax)", which comes last.
 */
export const taxSummary: ReportDefinition = {
  id: "tax-summary",
  title: "Tax summary",
  description: "Taxable amounts and tax over a period, per tax rate.",
  params: ["period", "customer", "currency"],
  columns: [TAX_RATE_NAME.id, PERCENT.id, CURRENCY.id, TAXABLE.id, TAX.id],
  optional: [TAX_RATE_ID.id, COUNTRY.id, INVOICES.id],
  totals: [TAXABLE.id, TAX.id],
  ownColumns: [TAX_RATE_ID, PERCENT, COUNTRY, TAXABLE],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.invoicesIssuedIn(params)) {
      const totals = source.details(invoice.id).totals;
      for (const line of totals.lines) {
        const rate = line.rate;
        const key = `${rate?.id ?? ""}|${invoice.currency}`;
        const group = groups.get(key) ?? {
          rateId: rate?.id ?? null,
          name: rate?.name ?? NO_TAX,
          percent: rate?.percent ?? "0",
          country: rate?.country ?? null,
          currency: invoice.currency,
          invoices: new Set<string>(),
          taxable: zero(invoice.currency),
          tax: zero(invoice.currency),
        };
        group.invoices.add(invoice.id);
        group.taxable = add(group.taxable, line.net);
        group.tax = add(group.tax, line.tax);
        groups.set(key, group);
      }
    }
    return [...groups.values()]
      .sort((a, b) => {
        if (a.currency !== b.currency) return a.currency < b.currency ? -1 : 1;
        if ((a.rateId === null) !== (b.rateId === null)) return a.rateId === null ? 1 : -1;
        return byName(a.name, b.name) || ((a.rateId ?? "") < (b.rateId ?? "") ? -1 : 1);
      })
      .map((group) =>
        makeRow(taxSummary, {
          tax_rate_name: group.name,
          percent: group.percent,
          currency: group.currency,
          taxable: group.taxable,
          tax: group.tax,
          tax_rate_id: group.rateId,
          country: group.country,
          invoices: group.invoices.size,
        }),
      );
  },
};
