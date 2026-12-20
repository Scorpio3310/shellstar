import { CustomerRepository } from "../store/customers-repo.ts";
import { InvoiceRepository } from "../store/invoices-repo.ts";
import type { InvoiceFilter } from "../store/invoices-repo.ts";
import { PaymentRepository } from "../store/payments-repo.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import { CreditNoteRepository } from "../store/credit-notes-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Store } from "../store/store.ts";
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

/** The read side of invoices. */
export class InvoiceReader {
  readonly repo: InvoiceRepository;
  readonly #store: Store;

  constructor(deps: Deps) {
    this.#store = deps.store;
    this.repo = new InvoiceRepository(deps.store);
  }

  get(id: string): Invoice {
    return this.repo.require(id);
  }

  #paymentsOf(id: string): Payment[] {
    return new PaymentRepository(this.#store).forInvoice(id);
  }

  #creditNotesOf(id: string): CreditNote[] {
    return new CreditNoteRepository(this.#store).forInvoice(id);
  }

  totalsFor(invoice: Invoice): InvoiceTotals {
    const { tax_exempt: taxExempt } = new CustomerRepository(this.#store).require(invoice.customer_id);
    return computeTotals({
      invoice,
      taxRates: new TaxRateRepository(this.#store).byId(),
      taxExempt,
      payments: this.#paymentsOf(invoice.id),
      creditNotes: this.#creditNotesOf(invoice.id),
    });
  }

  details(id: string): InvoiceDetails {
    const invoice = this.get(id);
    const customer = new CustomerRepository(this.#store).require(invoice.customer_id);
    const totals = this.totalsFor(invoice);
    return { invoice, customer, totals, payments: this.#paymentsOf(id), creditNotes: this.#creditNotesOf(id) };
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return this.repo.list(filter, page);
  }
}
