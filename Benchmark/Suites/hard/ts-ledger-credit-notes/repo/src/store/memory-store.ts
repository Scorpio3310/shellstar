import { MemoryCollection } from "./collection.ts";
import { MemorySequences } from "./sequences.ts";
import { emptyData } from "./store.ts";
import type { Store, StoreData } from "./store.ts";
import type { Customer } from "../customers/customer.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { Payment } from "../payments/payment.ts";
import type { TaxRate } from "../tax/tax-rate.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import type { OutboxMessage } from "../render/outbox-message.ts";
import type { LedgerEvent } from "../events/event.ts";
import type { RecurringSchedule } from "../recurring/schedule.ts";
import type { Product } from "../products/product.ts";
import type { WebhookDelivery, WebhookEndpoint } from "../webhooks/webhook.ts";
import type { IdempotentResponse } from "../http/idempotency.ts";
import type { ColumnPreference } from "../preferences/preference.ts";
import type { SavedReport } from "../reports/saved/saved-report.ts";
import type { ReportSubscription } from "../reports/subscriptions/subscription.ts";
import type { ReportDelivery } from "../reports/subscriptions/delivery.ts";

export class MemoryStore implements Store {
  readonly customers: MemoryCollection<Customer>;
  readonly invoices: MemoryCollection<Invoice>;
  readonly payments: MemoryCollection<Payment>;
  readonly taxRates: MemoryCollection<TaxRate>;
  readonly creditNotes: MemoryCollection<CreditNote>;
  readonly outbox: MemoryCollection<OutboxMessage>;
  readonly events: MemoryCollection<LedgerEvent>;
  readonly recurring: MemoryCollection<RecurringSchedule>;
  readonly products: MemoryCollection<Product>;
  readonly webhookEndpoints: MemoryCollection<WebhookEndpoint>;
  readonly webhookDeliveries: MemoryCollection<WebhookDelivery>;
  readonly idempotency: MemoryCollection<IdempotentResponse>;
  readonly columnPreferences: MemoryCollection<ColumnPreference>;
  readonly savedReports: MemoryCollection<SavedReport>;
  readonly reportSubscriptions: MemoryCollection<ReportSubscription>;
  readonly reportDeliveries: MemoryCollection<ReportDelivery>;
  readonly sequences: MemorySequences;
  protected dirty = false;

  constructor(data: StoreData = emptyData()) {
    const touch = () => {
      this.dirty = true;
    };
    this.customers = new MemoryCollection("customers", data.customers, touch);
    this.invoices = new MemoryCollection("invoices", data.invoices, touch);
    this.payments = new MemoryCollection("payments", data.payments, touch);
    this.taxRates = new MemoryCollection("tax_rates", data.tax_rates, touch);
    this.creditNotes = new MemoryCollection("credit_notes", data.credit_notes, touch);
    this.outbox = new MemoryCollection("outbox", data.outbox, touch);
    this.events = new MemoryCollection("events", data.events, touch);
    this.recurring = new MemoryCollection("recurring", data.recurring, touch);
    this.products = new MemoryCollection("products", data.products, touch);
    this.webhookEndpoints = new MemoryCollection("webhook_endpoints", data.webhook_endpoints, touch);
    this.webhookDeliveries = new MemoryCollection("webhook_deliveries", data.webhook_deliveries, touch);
    this.idempotency = new MemoryCollection("idempotency", data.idempotency, touch);
    this.columnPreferences = new MemoryCollection("column_preferences", data.column_preferences, touch);
    this.savedReports = new MemoryCollection("saved_reports", data.saved_reports, touch);
    this.reportSubscriptions = new MemoryCollection("report_subscriptions", data.report_subscriptions, touch);
    this.reportDeliveries = new MemoryCollection("report_deliveries", data.report_deliveries, touch);
    this.sequences = new MemorySequences(data.sequences, touch);
  }

  async save(): Promise<void> {
    this.dirty = false;
  }

  data(): StoreData {
    return {
      version: 1,
      customers: this.customers.snapshot(),
      invoices: this.invoices.snapshot(),
      payments: this.payments.snapshot(),
      tax_rates: this.taxRates.snapshot(),
      credit_notes: this.creditNotes.snapshot(),
      outbox: this.outbox.snapshot(),
      events: this.events.snapshot(),
      recurring: this.recurring.snapshot(),
      products: this.products.snapshot(),
      webhook_endpoints: this.webhookEndpoints.snapshot(),
      webhook_deliveries: this.webhookDeliveries.snapshot(),
      idempotency: this.idempotency.snapshot(),
      column_preferences: this.columnPreferences.snapshot(),
      saved_reports: this.savedReports.snapshot(),
      report_subscriptions: this.reportSubscriptions.snapshot(),
      report_deliveries: this.reportDeliveries.snapshot(),
      sequences: this.sequences.snapshot(),
    };
  }
}

export function createMemoryStore(data?: StoreData): MemoryStore {
  return new MemoryStore(data);
}
