import { dateRange } from "../http/query.ts";
import { text } from "../http/response.ts";
import type { Router } from "../http/router.ts";
import { exportInvoicesCsv } from "../export/invoices-csv.ts";
import { exportPaymentsCsv } from "../export/payments-csv.ts";
import type { Services } from "../services.ts";

function attachment(name: string): Record<string, string> {
  return { "content-disposition": `attachment; filename="${name}"` };
}

export function exportRoutes(router: Router, services: Services): void {
  router.get("/v1/exports/invoices.csv", (request) => {
    const range = dateRange(request.query);
    return text(200, exportInvoicesCsv(services.invoices, range), "text/csv; charset=utf-8", attachment("invoices.csv"));
  });

  router.get("/v1/exports/payments.csv", (request) => {
    const range = dateRange(request.query);
    return text(200, exportPaymentsCsv(services.payments, services.invoices, range), "text/csv; charset=utf-8", attachment("payments.csv"));
  });
}
