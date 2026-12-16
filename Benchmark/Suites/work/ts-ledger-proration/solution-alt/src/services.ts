import { CustomerService } from "./customers/service.ts";
import { TaxRateService } from "./tax/service.ts";
import { InvoiceService } from "./invoices/service.ts";
import { PaymentService } from "./payments/service.ts";
import { CreditNoteService } from "./credit-notes/service.ts";
import { ReminderService } from "./reminders/service.ts";
import { RecurringService } from "./recurring/service.ts";
import { PlanChangeService } from "./recurring/plan-change.ts";
import { EventLog } from "./events/log.ts";
import { ProductService } from "./products/service.ts";
import { WebhookService } from "./webhooks/service.ts";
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
  planChanges: PlanChangeService;
  events: EventLog;
  products: ProductService;
  webhooks: WebhookService;
}

export function createServices(deps: Deps): Services {
  const invoices = new InvoiceService(deps);
  const creditNotes = new CreditNoteService(deps, invoices);
  return {
    deps,
    customers: new CustomerService(deps),
    taxRates: new TaxRateService(deps),
    invoices,
    payments: new PaymentService(deps, invoices),
    creditNotes,
    reminders: new ReminderService(deps, invoices),
    recurring: new RecurringService(deps, invoices),
    planChanges: new PlanChangeService(deps, invoices, creditNotes),
    events: new EventLog(deps),
    products: new ProductService(deps),
    webhooks: new WebhookService(deps),
  };
}
