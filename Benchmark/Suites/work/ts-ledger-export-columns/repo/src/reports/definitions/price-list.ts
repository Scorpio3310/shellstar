import { byName } from "../source.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, PRODUCT_ID, PRODUCT_NAME, TAX_RATE_NAME, UNIT_LABEL } from "../columns/common.ts";

const UNIT_PRICE = column("unit_price", "Unit price", "decimal", "The price of one, before tax, as the product has it: up to six decimals.");
const DESCRIPTION = column("description", "Description", "text", "The product's description.");

/**
 * The price list: every product on sale, one line per currency it has a price in, by name. For the
 * sales team and the website; nothing in it depends on a date.
 */
export const priceList: ReportDefinition = {
  id: "price-list",
  title: "Price list",
  description: "Products on sale and their prices, per currency.",
  params: ["currency"],
  columns: [PRODUCT_NAME.id, CURRENCY.id, UNIT_PRICE.id, UNIT_LABEL.id, TAX_RATE_NAME.id],
  optional: [PRODUCT_ID.id, DESCRIPTION.id],
  totals: [],
  ownColumns: [UNIT_PRICE, DESCRIPTION],
  rows(source, params): ReportRow[] {
    const rows: { name: string; currency: string; row: ReportRow }[] = [];
    for (const product of source.products()) {
      if (!product.active) continue;
      const rate = product.tax_rate_id === null ? undefined : source.taxRate(product.tax_rate_id);
      for (const [currency, price] of Object.entries(product.prices)) {
        if (params.currency !== null && currency !== params.currency) continue;
        rows.push({
          name: product.name,
          currency,
          row: makeRow(priceList, {
            product_name: product.name,
            currency,
            unit_price: price,
            unit_label: product.unit_label,
            tax_rate_name: rate?.name ?? "(no tax)",
            product_id: product.id,
            description: product.description,
          }),
        });
      }
    }
    return rows.sort((a, b) => byName(a.name, b.name) || (a.currency < b.currency ? -1 : a.currency > b.currency ? 1 : 0)).map((entry) => entry.row);
  },
};
