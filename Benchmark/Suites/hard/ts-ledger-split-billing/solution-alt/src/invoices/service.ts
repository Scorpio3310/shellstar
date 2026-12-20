import type { InvoiceRepository, InvoiceFilter } from "../store/invoices-repo.ts";
import type { PageRequest, PageResult } from "../store/page.ts";
import type { Deps } from "../deps.ts";
import type { InvoiceTotals } from "./totals.ts";
import { InvoiceReader } from "./reader.ts";
import type { InvoiceDetails } from "./reader.ts";
import { InvoiceDrafts } from "./drafts.ts";
import { InvoiceIssuing } from "./issuing.ts";
import type { Invoice } from "./invoice.ts";
import type { InvoiceChanges, NewInvoice, NewLine } from "./validation.ts";

export type { InvoiceDetails };

/** The invoices, for everything that uses them. Each call goes to the part that does that job. */
export class InvoiceService {
  readonly reader: InvoiceReader;
  readonly drafts: InvoiceDrafts;
  readonly issuing: InvoiceIssuing;

  constructor(deps: Deps) {
    this.reader = new InvoiceReader(deps);
    this.drafts = new InvoiceDrafts(deps);
    this.issuing = new InvoiceIssuing(deps);
  }

  get repo(): InvoiceRepository {
    return this.reader.repo;
  }

  // Reading.
  get(id: string): Invoice { return this.reader.get(id); }
  totalsFor(invoice: Invoice): InvoiceTotals { return this.reader.totalsFor(invoice); }
  details(id: string): InvoiceDetails { return this.reader.details(id); }
  list(filter: InvoiceFilter, page: PageRequest): PageResult<Invoice> { return this.reader.list(filter, page); }

  // Drafts.
  create(input: NewInvoice): Invoice { return this.drafts.create(input); }
  update(id: string, changes: InvoiceChanges): Invoice { return this.drafts.update(id, changes); }
  duplicate(id: string): Invoice { return this.drafts.duplicate(id); }
  addLine(id: string, line: NewLine): Invoice { return this.drafts.addLine(id, line); }
  removeLine(id: string, lineId: string): Invoice { return this.drafts.removeLine(id, lineId); }
  deleteDraft(id: string): void { this.drafts.deleteDraft(id); }

  // Issuing.
  finalize(id: string): Invoice { return this.issuing.finalize(id); }
  void(id: string): Invoice { return this.issuing.void(id); }
  markUncollectible(id: string): Invoice { return this.issuing.markUncollectible(id); }
  settle(id: string): Invoice { return this.issuing.settle(id); }
}
