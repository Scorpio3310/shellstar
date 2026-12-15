import { add as addDecimal, normalize, parseDecimal, toPlainString, fromInteger } from "../../money/decimal.ts";
import type { Decimal } from "../../money/decimal.ts";
import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, PRODUCT_ID, PRODUCT_NAME, TAX, UNIT_LABEL } from "../columns/common.ts";

const LINES = column("lines", "Lines", "count", "How many invoice lines the row counts.");
const QUANTITY = column("quantity", "Quantity", "decimal", "The quantities of those lines, added up.");
const NET = column("net", "Net", "amount", "The lines' amounts before tax, each rounded as on its invoice.");

export const NO_PRODUCT = "(no product)";

interface Group {
  productId: string | null;
  name: string;
  unit: string | null;
  currency: string;
  lines: number;
  quantity: Decimal;
  net: Money;
  tax: Money;
}

/**
 * Sales by product over a period: the lines of invoices issued in it, summed per product and currency.
 * Lines that name no product are one group, "(no product)", which comes last. A product that was renamed
 * shows its name as it is now.
 */
export const salesByProduct: ReportDefinition = {
  id: "sales-by-product",
  title: "Sales by product",
  description: "What was sold over a period, per product.",
  params: ["period", "customer", "currency"],
  columns: [PRODUCT_NAME.id, CURRENCY.id, LINES.id, QUANTITY.id, NET.id],
  optional: [PRODUCT_ID.id, UNIT_LABEL.id, TAX.id],
  totals: [LINES.id, NET.id, TAX.id],
  ownColumns: [LINES, QUANTITY, NET],
  rows(source, params): ReportRow[] {
    const groups = new Map<string, Group>();
    for (const invoice of source.invoicesIssuedIn(params)) {
      const totals = source.details(invoice.id).totals;
      invoice.lines.forEach((line, index) => {
        const productId = line.product_id ?? null;
        const product = productId === null ? undefined : source.product(productId);
        const key = `${productId ?? ""}|${invoice.currency}`;
        const group = groups.get(key) ?? {
          productId,
          name: product?.name ?? (productId === null ? NO_PRODUCT : productId),
          unit: product?.unit_label ?? null,
          currency: invoice.currency,
          lines: 0,
          quantity: fromInteger(0),
          net: zero(invoice.currency),
          tax: zero(invoice.currency),
        };
        group.lines += 1;
        group.quantity = addDecimal(group.quantity, parseDecimal(line.quantity));
        group.net = add(group.net, totals.lines[index].net);
        group.tax = add(group.tax, totals.lines[index].tax);
        groups.set(key, group);
      });
    }
    return [...groups.values()]
      .sort((a, b) => {
        if (a.currency !== b.currency) return a.currency < b.currency ? -1 : 1;
        if ((a.productId === null) !== (b.productId === null)) return a.productId === null ? 1 : -1;
        return byName(a.name, b.name) || ((a.productId ?? "") < (b.productId ?? "") ? -1 : 1);
      })
      .map((group) =>
        makeRow(salesByProduct, {
          product_name: group.name,
          currency: group.currency,
          lines: group.lines,
          quantity: toPlainString(normalize(group.quantity)),
          net: group.net,
          product_id: group.productId,
          unit_label: group.unit,
          tax: group.tax,
        }),
      );
  },
};
