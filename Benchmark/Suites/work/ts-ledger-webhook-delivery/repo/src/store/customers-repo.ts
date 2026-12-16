import { NotFoundError } from "../util/errors.ts";
import { newestFirst, paginate } from "./page.ts";
import type { PageRequest, PageResult } from "./page.ts";
import type { Store } from "./store.ts";
import type { Customer } from "../customers/customer.ts";

export interface CustomerFilter {
  email?: string;
  includeArchived?: boolean;
}

export class CustomerRepository {
  readonly #store: Store;

  constructor(store: Store) {
    this.#store = store;
  }

  find(id: string): Customer | undefined {
    return this.#store.customers.get(id);
  }

  require(id: string): Customer {
    const customer = this.find(id);
    if (!customer) throw new NotFoundError("customer", id);
    return customer;
  }

  findByEmail(email: string): Customer | undefined {
    const wanted = email.toLowerCase();
    return this.#store.customers.all().find((customer) => customer.email.toLowerCase() === wanted);
  }

  list(filter: CustomerFilter, page: PageRequest): PageResult<Customer> {
    const email = filter.email?.toLowerCase();
    const matching = this.#store.customers
      .all()
      .filter((customer) => filter.includeArchived || customer.archived_at === null)
      .filter((customer) => email === undefined || customer.email.toLowerCase() === email)
      .sort(newestFirst);
    return paginate(matching, page);
  }

  insert(customer: Customer): void {
    this.#store.customers.insert(customer);
  }

  update(customer: Customer): void {
    this.#store.customers.update(customer);
  }
}
