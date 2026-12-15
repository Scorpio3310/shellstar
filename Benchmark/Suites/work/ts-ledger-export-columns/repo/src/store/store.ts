import type { Collection } from "./collection.ts";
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

/** Counters that hand out invoice and credit-note numbers. Each name counts on its own, from 1. */
export interface Sequences {
  next(name: string): number;
  peek(name: string): number;
}

export interface Store {
  readonly customers: Collection<Customer>;
  readonly invoices: Collection<Invoice>;
  readonly payments: Collection<Payment>;
  readonly taxRates: Collection<TaxRate>;
  readonly creditNotes: Collection<CreditNote>;
  readonly outbox: Collection<OutboxMessage>;
  readonly events: Collection<LedgerEvent>;
  readonly recurring: Collection<RecurringSchedule>;
  readonly products: Collection<Product>;
  readonly webhookEndpoints: Collection<WebhookEndpoint>;
  readonly webhookDeliveries: Collection<WebhookDelivery>;
  readonly idempotency: Collection<IdempotentResponse>;
  /** Report column layouts: the account's default ones and customers' own. Since 4.2. */
  readonly columnPreferences: Collection<ColumnPreference>;
  readonly savedReports: Collection<SavedReport>;
  readonly reportSubscriptions: Collection<ReportSubscription>;
  readonly reportDeliveries: Collection<ReportDelivery>;
  readonly sequences: Sequences;
  /** Writes what changed since the last save. The memory store has nothing to write. */
  save(): Promise<void>;
}

/** Everything a store holds, as a JSON file keeps it. */
export interface StoreData {
  version: 1;
  customers: Customer[];
  invoices: Invoice[];
  payments: Payment[];
  tax_rates: TaxRate[];
  credit_notes: CreditNote[];
  outbox: OutboxMessage[];
  events: LedgerEvent[];
  recurring: RecurringSchedule[];
  products: Product[];
  webhook_endpoints: WebhookEndpoint[];
  webhook_deliveries: WebhookDelivery[];
  idempotency: IdempotentResponse[];
  column_preferences: ColumnPreference[];
  saved_reports: SavedReport[];
  report_subscriptions: ReportSubscription[];
  report_deliveries: ReportDelivery[];
  sequences: Record<string, number>;
}

export function emptyData(): StoreData {
  return {
    version: 1,
    customers: [],
    invoices: [],
    payments: [],
    tax_rates: [],
    credit_notes: [],
    outbox: [],
    events: [],
    recurring: [],
    products: [],
    webhook_endpoints: [],
    webhook_deliveries: [],
    idempotency: [],
    column_preferences: [],
    saved_reports: [],
    report_subscriptions: [],
    report_deliveries: [],
    sequences: {},
  };
}
