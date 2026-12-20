import { CustomerRepository } from "../store/customers-repo.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { InvoiceFilter } from "../store/invoices-repo.ts";
import { PaymentRepository } from "../store/payments-repo.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import { CreditNoteRepository } from "../store/credit-notes-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import type { Customer } from "../customers/customer.ts";
import type { Payment } from "../payments/payment.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import { computeTotals } from "./totals.ts";
import type { InvoiceTotals } from "./totals.ts";
import type { Invoice } from "./invoice.ts";

/** An invoice with everything needed to show it: its customer, its amounts, and what was paid and credited. */
export interface InvoiceDetails {
  invoice: Invoice;
  customer: Customer;
  totals: InvoiceTotals;
  payments: Payment[];
  creditNotes: CreditNote[];
}

/** Reading invoices: one, a page of them, and their amounts. It changes nothing. */
export class InvoiceReader {
  readonly repo: InvoiceRepository;
  readonly #customers: CustomerRepository;
  readonly #payments: PaymentRepository;
  readonly #taxRates: TaxRateRepository;
  readonly #creditNotes: CreditNoteRepository;

  constructor(deps: Deps) {
    this.repo = new InvoiceRepository(deps.store);
    this.#customers = new CustomerRepository(deps.store);
    this.#payments = new PaymentRepository(deps.store);
    this.#taxRates = new TaxRateRepository(deps.store);
    this.#creditNotes = new CreditNoteRepository(deps.store);
  }

  get(id: string): Invoice {
    return this.repo.require(id);
  }

  totalsFor(invoice: Invoice): InvoiceTotals {
    const customer = this.#customers.require(invoice.customer_id);
    return computeTotals({
      invoice,
      taxRates: this.#taxRates.byId(),
      taxExempt: customer.tax_exempt,
      payments: this.#payments.forInvoice(invoice.id),
      creditNotes: this.#creditNotes.forInvoice(invoice.id),
    });
  }

  details(id: string): InvoiceDetails {
    const invoice = this.repo.require(id);
    return {
      invoice,
      customer: this.#customers.require(invoice.customer_id),
      totals: this.totalsFor(invoice),
      payments: this.#payments.forInvoice(id),
      creditNotes: this.#creditNotes.forInvoice(id),
    };
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return this.repo.list(filter, page);
  }
}
