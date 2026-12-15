import { ConflictError, ValidationError } from "../util/errors.ts";
import { toIsoDate, toIsoInstant } from "../util/dates.ts";
import { compare, isPositive, parseAmount, toDecimalString } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { PaymentRepository } from "../store/payments-repo.ts";
import type { PaymentFilter } from "../store/payments-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import {
  asInput,
  has,
  optionalDate,
  optionalString,
  rejectUnknown,
  requireOneOf,
  requireString,
} from "../validation/fields.ts";
import { isPayable } from "../invoices/lifecycle.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import { PAYMENT_METHODS } from "./payment.ts";
import type { Payment, PaymentMethod } from "./payment.ts";

export interface NewPayment {
  invoice_id: string;
  /** As the client sent it; read in the invoice's currency once the invoice is known. */
  amount: string;
  currency: string | null;
  method: PaymentMethod;
  reference: string | null;
  received_on: string | null;
}

export function parseNewPayment(body: unknown): NewPayment {
  const input = asInput(body);
  rejectUnknown(input, ["invoice", "amount", "currency", "method", "reference", "received_on"]);
  if (typeof input.amount !== "string") {
    throw new ValidationError('amount must be a decimal number in a string, such as "12.50"', "amount");
  }
  return {
    invoice_id: requireString(input, "invoice", 40),
    amount: input.amount.trim(),
    currency: has(input, "currency") ? requireString(input, "currency", 3).toUpperCase() : null,
    method: requireOneOf(input, "method", PAYMENT_METHODS),
    reference: optionalString(input, "reference", 140) ?? null,
    received_on: optionalDate(input, "received_on") ?? null,
  };
}

export class PaymentService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly repo: PaymentRepository;

  constructor(deps: Deps, invoices: InvoiceService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.repo = new PaymentRepository(deps.store);
  }

  /**
   * Records money received against an invoice. The amount is in the invoice's currency and may not be more
   * than is due; an invoice paid in full becomes paid.
   */
  record(input: NewPayment): Payment {
    const invoice = this.#invoices.repo.find(input.invoice_id);
    if (!invoice) throw new ValidationError(`No such invoice: ${input.invoice_id}`, "invoice");
    if (!isPayable(invoice)) {
      throw new ConflictError("invoice_not_payable", `A ${invoice.status} invoice takes no payments`);
    }
    if (input.currency !== null && input.currency !== invoice.currency) {
      throw new ValidationError(`The invoice is in ${invoice.currency}, not ${input.currency}`, "currency");
    }
    let amount: Money;
    try {
      amount = parseAmount(input.amount, invoice.currency);
    } catch (error) {
      throw new ValidationError((error as Error).message, "amount");
    }
    if (!isPositive(amount)) throw new ValidationError("amount must be more than zero", "amount");
    const due = this.#invoices.totalsFor(invoice).due;
    if (compare(amount, due) > 0) {
      throw new ConflictError("overpayment", `Only ${toDecimalString(due)} ${due.currency} is due on this invoice`);
    }
    const now = this.#deps.clock.now();
    const today = toIsoDate(now);
    if (input.received_on !== null && input.received_on > today) {
      throw new ValidationError("received_on cannot be in the future", "received_on");
    }
    const payment: Payment = {
      id: this.#deps.ids.next("pay"),
      invoice_id: invoice.id,
      amount_minor: amount.minor,
      currency: invoice.currency,
      method: input.method,
      reference: input.reference,
      received_on: input.received_on ?? today,
      created_at: toIsoInstant(now),
    };
    this.repo.insert(payment);
    new EventLog(this.#deps).record("payment.recorded", payment.id, {
      invoice: invoice.id,
      amount: toDecimalString(amount),
      currency: payment.currency,
    });
    this.#invoices.settle(invoice.id);
    return payment;
  }

  get(id: string): Payment {
    return this.repo.require(id);
  }

  list(filter: PaymentFilter, page: PageRequest): PageResult<Payment> {
    return this.repo.list(filter, page);
  }
}
