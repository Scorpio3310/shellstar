import { NotFoundError } from "../util/errors.ts";
import { inRange } from "../util/dates.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { Payment } from "../payments/payment.ts";

export interface PaymentFilter {
  invoiceId?: string;
  receivedFrom?: string;
  receivedTo?: string;
}

export class PaymentRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  require(id: string): Payment {
    const payment = this.#store.payments.get(id);
    if (!payment) throw new NotFoundError("payment", id);
    return payment;
  }

  forInvoice(invoiceId: string): Payment[] {
    return this.#store.payments.all().filter((payment) => payment.invoice_id === invoiceId);
  }

  matching(filter: PaymentFilter): Payment[] {
    return this.#store.payments
      .all()
      .filter((payment) => filter.invoiceId === undefined || payment.invoice_id === filter.invoiceId)
      .filter((payment) => inRange(payment.received_on, filter.receivedFrom ?? null, filter.receivedTo ?? null))
      .sort(newestFirst);
  }

  list(filter: PaymentFilter, page: PageRequest): PageResult<Payment> {
    return paginate(this.matching(filter), page);
  }

  insert(payment: Payment): void {
    this.#store.payments.insert(payment);
  }
}
