import { CustomerService } from "./customers/service.ts";
import { TaxRateService } from "./tax/service.ts";
import { InvoiceService } from "./invoices/service.ts";
import { PaymentService } from "./payments/service.ts";
import { CreditNoteService } from "./credit-notes/service.ts";
import { ReminderService } from "./reminders/service.ts";
import { RecurringService } from "./recurring/service.ts";
import { EventLog } from "./events/log.ts";
import { ProductService } from "./products/service.ts";
import { WebhookService } from "./webhooks/service.ts";
import { PreferenceService } from "./preferences/service.ts";
import { ReportService } from "./reports/service.ts";
import { SavedReportService } from "./reports/saved/service.ts";
import { SubscriptionService } from "./reports/subscriptions/service.ts";
import type { Deps } from "./deps.ts";

/** Every service, built once from the same store, clock, ids and configuration. The HTTP app and the CLI share it. */
export interface Services {
  deps: Deps;
  customers: CustomerService;
  taxRates: TaxRateService;
  invoices: InvoiceService;
  payments: PaymentService;
  creditNotes: CreditNoteService;
  reminders: ReminderService;
  recurring: RecurringService;
  events: EventLog;
  products: ProductService;
  webhooks: WebhookService;
  preferences: PreferenceService;
  reports: ReportService;
  savedReports: SavedReportService;
  subscriptions: SubscriptionService;
}

export function createServices(deps: Deps): Services {
  const invoices = new InvoiceService(deps);
  const preferences = new PreferenceService(deps);
  const reports = new ReportService(deps, invoices, preferences);
  const savedReports = new SavedReportService(deps, reports);
  return {
    deps,
    customers: new CustomerService(deps),
    taxRates: new TaxRateService(deps),
    invoices,
    payments: new PaymentService(deps, invoices),
    creditNotes: new CreditNoteService(deps, invoices),
    reminders: new ReminderService(deps, invoices),
    recurring: new RecurringService(deps, invoices),
    events: new EventLog(deps),
    products: new ProductService(deps),
    webhooks: new WebhookService(deps),
    preferences,
    reports,
    savedReports,
    subscriptions: new SubscriptionService(deps, savedReports),
  };
}
