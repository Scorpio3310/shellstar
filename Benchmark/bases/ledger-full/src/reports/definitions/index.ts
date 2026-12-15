import type { ReportDefinition } from "../report.ts";
import { agedReceivables } from "./aged-receivables.ts";
import { agedReceivablesSummary } from "./aged-summary.ts";
import { openInvoices } from "./open-invoices.ts";
import { customerBalances } from "./customer-balances.ts";
import { salesByCustomer } from "./sales-by-customer.ts";
import { salesByProduct } from "./sales-by-product.ts";
import { taxSummary } from "./tax-summary.ts";
import { revenueByMonth } from "./revenue-by-month.ts";
import { paymentsReceived } from "./payments-received.ts";
import { creditNotesIssued } from "./credit-notes.ts";
import { invoiceRegister } from "./invoice-register.ts";
import { paymentsByMethod } from "./payments-by-method.ts";
import { uncollectibleInvoices } from "./uncollectible.ts";
import { recurringRevenue } from "./recurring-revenue.ts";
import { collectionsByMonth } from "./collections-by-month.ts";
import { dsoByMonth } from "./dso-by-month.ts";
import { priceList } from "./price-list.ts";
import { cashForecast } from "./cash-forecast.ts";
import { topCustomers } from "./top-customers.ts";
import { invoiceStates } from "./invoice-states.ts";
import { daysToPay } from "./days-to-pay.ts";
import { customerActivity } from "./customer-activity.ts";
import { creditsByReason } from "./credits-by-reason.ts";

/** Every report, in the order `GET /v1/reports` and `ledger report list` give them. */
export const REPORTS: readonly ReportDefinition[] = [
  agedReceivables,
  agedReceivablesSummary,
  openInvoices,
  customerBalances,
  customerActivity,
  cashForecast,
  invoiceStates,
  uncollectibleInvoices,
  invoiceRegister,
  salesByCustomer,
  salesByProduct,
  topCustomers,
  taxSummary,
  revenueByMonth,
  collectionsByMonth,
  dsoByMonth,
  recurringRevenue,
  paymentsReceived,
  paymentsByMethod,
  daysToPay,
  creditNotesIssued,
  creditsByReason,
  priceList,
];
