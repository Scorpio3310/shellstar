import { ConflictError } from "../util/errors.ts";
import { toIsoInstant } from "../util/dates.ts";
import { CustomerRepository } from "../store/customers-repo.ts";
import type { CustomerFilter } from "../store/customers-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import { EventLog } from "../events/log.ts";
import type { Customer } from "./customer.ts";
import type { CustomerChanges, NewCustomer } from "./validation.ts";

export class CustomerService {
  readonly #deps: Deps;
  readonly repo: CustomerRepository;
  readonly #events: EventLog;

  constructor(deps: Deps) {
    this.#deps = deps;
    this.repo = new CustomerRepository(deps.store);
    this.#events = new EventLog(deps);
  }

  create(input: NewCustomer): Customer {
    if (this.repo.findByEmail(input.email)) {
      throw new ConflictError("email_taken", `A customer with the email ${input.email} exists already`);
    }
    const { config, clock, ids } = this.#deps;
    const customer: Customer = {
      id: ids.next("cus"),
      name: input.name,
      email: input.email,
      currency: input.currency,
      locale: input.locale ?? config.defaultLocale,
      payment_terms_days: input.payment_terms_days ?? config.defaultPaymentTermsDays,
      tax_exempt: input.tax_exempt ?? false,
      tax_rounding: input.tax_rounding ?? "line",
      tax_id: input.tax_id ?? null,
      address: input.address ?? null,
      created_at: toIsoInstant(clock.now()),
      archived_at: null,
    };
    this.repo.insert(customer);
    this.#events.record("customer.created", customer.id, { email: customer.email, currency: customer.currency });
    return customer;
  }

  get(id: string): Customer {
    return this.repo.require(id);
  }

  list(filter: CustomerFilter, page: PageRequest): PageResult<Customer> {
    return this.repo.list(filter, page);
  }

  update(id: string, changes: CustomerChanges): Customer {
    const customer = this.repo.require(id);
    if (changes.email !== undefined && changes.email.toLowerCase() !== customer.email.toLowerCase()) {
      const other = this.repo.findByEmail(changes.email);
      if (other && other.id !== id) {
        throw new ConflictError("email_taken", `A customer with the email ${changes.email} exists already`);
      }
    }
    const updated: Customer = {
      ...customer,
      ...Object.fromEntries(Object.entries(changes).filter(([, value]) => value !== undefined)),
    };
    this.repo.update(updated);
    this.#events.record("customer.updated", id, { fields: Object.keys(changes).filter((key) => changes[key as keyof CustomerChanges] !== undefined) });
    return updated;
  }

  /** Archived customers keep their invoices but get no new ones and drop out of lists. */
  archive(id: string): Customer {
    const customer = this.repo.require(id);
    if (customer.archived_at !== null) return customer;
    const archived = { ...customer, archived_at: toIsoInstant(this.#deps.clock.now()) };
    this.repo.update(archived);
    this.#events.record("customer.archived", id);
    return archived;
  }
}
