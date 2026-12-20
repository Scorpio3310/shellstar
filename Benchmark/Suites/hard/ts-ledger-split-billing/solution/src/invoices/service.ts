import type { InvoiceRepository } from "../store/invoices-repo.ts";
import type { InvoiceFilter } from "../store/invoices-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import type { InvoiceTotals } from "./totals.ts";
import { InvoiceDrafts } from "./drafts.ts";
import { InvoiceIssuing } from "./issuing.ts";
import { InvoiceReader } from "./reader.ts";
import type { InvoiceDetails } from "./reader.ts";
import type { Invoice } from "./invoice.ts";
import type { InvoiceChanges, NewInvoice, NewLine } from "./validation.ts";

export type { InvoiceDetails } from "./reader.ts";

/**
 * Everything about invoices, in one place for the routes, the command line and the other services. The work
 * is done by three parts, which can also be used on their own: `reader` (reading and amounts), `drafts`
 * (making and changing drafts) and `issuing` (finalizing, voiding, writing off, settling).
 */
export class InvoiceService {
  readonly reader: InvoiceReader;
  readonly drafts: InvoiceDrafts;
  readonly issuing: InvoiceIssuing;
  readonly repo: InvoiceRepository;

  constructor(deps: Deps) {
    this.reader = new InvoiceReader(deps);
    this.drafts = new InvoiceDrafts(deps);
    this.issuing = new InvoiceIssuing(deps);
    this.repo = this.reader.repo;
  }

  create(input: NewInvoice): Invoice {
    return this.drafts.create(input);
  }

  get(id: string): Invoice {
    return this.reader.get(id);
  }

  totalsFor(invoice: Invoice): InvoiceTotals {
    return this.reader.totalsFor(invoice);
  }

  details(id: string): InvoiceDetails {
    return this.reader.details(id);
  }

  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> {
    return this.reader.list(filter, page);
  }

  update(id: string, changes: InvoiceChanges): Invoice {
    return this.drafts.update(id, changes);
  }

  duplicate(id: string): Invoice {
    return this.drafts.duplicate(id);
  }

  addLine(id: string, line: NewLine): Invoice {
    return this.drafts.addLine(id, line);
  }

  removeLine(id: string, lineId: string): Invoice {
    return this.drafts.removeLine(id, lineId);
  }

  deleteDraft(id: string): void {
    this.drafts.deleteDraft(id);
  }

  finalize(id: string): Invoice {
    return this.issuing.finalize(id);
  }

  void(id: string): Invoice {
    return this.issuing.void(id);
  }

  markUncollectible(id: string): Invoice {
    return this.issuing.markUncollectible(id);
  }

  settle(id: string): Invoice {
    return this.issuing.settle(id);
  }
}
