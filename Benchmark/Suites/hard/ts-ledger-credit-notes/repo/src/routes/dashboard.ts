import { optionalDateParam, optionalParam } from "../http/query.ts";
import { invalidParameter } from "../http/errors.ts";
import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { isSupportedCurrency } from "../money/currency.ts";
import { toDecimalString } from "../money/money.ts";
import { buildDashboard } from "../reports/dashboard.ts";
import type { Dashboard } from "../reports/dashboard.ts";
import type { Services } from "../services.ts";

export function serializeDashboard(dashboard: Dashboard): Record<string, unknown> {
  return {
    object: "dashboard",
    as_of: dashboard.asOf,
    currencies: dashboard.currencies.map((figure) => ({
      currency: figure.currency,
      receivables: toDecimalString(figure.receivables),
      overdue: toDecimalString(figure.overdue),
      open_invoices: figure.openInvoices,
      dso: figure.dso,
      invoiced_this_month: toDecimalString(figure.invoicedThisMonth),
      invoiced_last_month: toDecimalString(figure.invoicedLastMonth),
      collected_this_month: toDecimalString(figure.collectedThisMonth),
      top_customers: figure.topCustomers.map((customer) => ({ customer: customer.customerId, name: customer.name, total: toDecimalString(customer.total) })),
    })),
  };
}

/** `GET /v1/dashboard`: the figures a front page shows, with `as_of` and `currency` as the reports take them. */
export function dashboardRoutes(router: Router, services: Services): void {
  router.get("/v1/dashboard", (request) => {
    const asOf = optionalDateParam(request.query, "as_of") ?? services.reports.today();
    const currency = optionalParam(request.query, "currency")?.toUpperCase() ?? null;
    if (currency !== null && !isSupportedCurrency(currency)) throw invalidParameter("currency", `Unsupported currency: ${currency}`);
    return json(200, serializeDashboard(buildDashboard(services.reports, asOf, currency)));
  });
}
