import { ConflictError, NotFoundError, ValidationError } from "../util/errors.ts";
import { addMonths, parseIsoDate, toIsoDate, toIsoInstant } from "../util/dates.ts";
import { lineNet, computeTotals } from "../invoices/totals.ts";
import { isNegative, isPositive, negate, sum, toDecimalString } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { TaxRateRepository } from "../store/tax-rates-repo.ts";
import { newestFirst } from "../store/page.ts";
import {
  asInput,
  nested,
  optionalBoolean,
  optionalDate,
  optionalString,
  rejectUnknown,
  requireArray,
  requireDate,
  requireOneOf,
  requireString,
} from "../validation/fields.ts";
import { parseLine } from "../invoices/validation.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { CreditNoteService } from "../credit-notes/service.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import { currentPeriod, prorate, prorationLine, split } from "./proration.ts";
import type { BillingPeriod, ProrationLine } from "./proration.ts";
import { EventLog } from "../events/log.ts";
import type { Deps } from "../deps.ts";
import { monthsIn, RECURRING_INTERVALS } from "./schedule.ts";
import type { RecurringInterval, RecurringSchedule } from "./schedule.ts";
import type { NewLine } from "../invoices/validation.ts";

export interface NewSchedule {
  customer_id: string;
  lines: NewLine[];
  memo: string | null;
  interval: RecurringInterval;
  start_on: string;
  end_on: string | null;
  auto_finalize: boolean;
}

export function parseNewSchedule(body: unknown): NewSchedule {
  const input = asInput(body);
  rejectUnknown(input, ["customer", "lines", "memo", "interval", "start_on", "end_on", "auto_finalize"]);
  const lines = parseLines(input);
  const startOn = requireDate(input, "start_on");
  const endOn = optionalDate(input, "end_on") ?? null;
  if (endOn !== null && endOn < startOn) throw new ValidationError("end_on must not be before start_on", "end_on");
  return {
    customer_id: requireString(input, "customer", 40),
    lines,
    memo: optionalString(input, "memo", 2000) ?? null,
    interval: requireOneOf(input, "interval", RECURRING_INTERVALS),
    start_on: startOn,
    end_on: endOn,
    auto_finalize: optionalBoolean(input, "auto_finalize") ?? false,
  };
}

export interface PlanChange {
  lines: NewLine[];
  /** The day the new plan starts; today when not given. */
  effective_on: string | null;
}

function parseLines(input: Record<string, unknown>): NewLine[] {
  const lines = requireArray(input, "lines", 50).map((raw, index) => nested(`lines[${index}]`, () => parseLine(raw)));
  if (lines.length === 0) throw new ValidationError("A schedule needs at least one line", "lines");
  return lines;
}

export function parsePlanChange(body: unknown): PlanChange {
  const input = asInput(body);
  rejectUnknown(input, ["lines", "effective_on"]);
  return { lines: parseLines(input), effective_on: optionalDate(input, "effective_on") ?? null };
}

export interface PlanChangeResult {
  schedule: RecurringSchedule;
  effective_on: string;
  /** The period that was prorated, with the days left in it; null when nothing was. */
  period: (BillingPeriod & { days_left: number }) | null;
  invoice: Invoice | null;
  creditNote: CreditNote | null;
}

/** A plan line as it is priced: a product's description and price filled in. */
interface PricedLine {
  description: string;
  full: Money;
  tax_rate_id: string | null;
}

export interface RunResult {
  schedule: RecurringSchedule;
  invoice: Invoice;
}

export class RecurringService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly #creditNotes: CreditNoteService;
  readonly #events: EventLog;

  constructor(deps: Deps, invoices: InvoiceService, creditNotes: CreditNoteService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.#creditNotes = creditNotes;
    this.#events = new EventLog(deps);
  }

  create(input: NewSchedule): RecurringSchedule {
    const customer = this.#deps.store.customers.get(input.customer_id);
    if (!customer) throw new ValidationError(`No such customer: ${input.customer_id}`, "customer");
    if (customer.archived_at !== null) throw new ConflictError("customer_archived", `Customer ${customer.id} is archived`);
    const schedule: RecurringSchedule = {
      id: this.#deps.ids.next("rec"),
      customer_id: customer.id,
      lines: input.lines,
      memo: input.memo,
      interval: input.interval,
      anchor_day: parseIsoDate(input.start_on).getUTCDate(),
      next_run_on: input.start_on,
      end_on: input.end_on,
      auto_finalize: input.auto_finalize,
      active: true,
      last_invoice_id: null,
      created_at: toIsoInstant(this.#deps.clock.now()),
    };
    this.#deps.store.recurring.insert(schedule);
    return schedule;
  }

  get(id: string): RecurringSchedule {
    const schedule = this.#deps.store.recurring.get(id);
    if (!schedule) throw new NotFoundError("recurring schedule", id);
    return schedule;
  }

  list(): RecurringSchedule[] {
    return this.#deps.store.recurring.all().sort(newestFirst);
  }

  setActive(id: string, active: boolean): RecurringSchedule {
    const schedule = { ...this.get(id), active };
    this.#deps.store.recurring.update(schedule);
    return schedule;
  }

  /**
   * Gives the schedule new lines. A change that takes effect inside the period the schedule last invoiced
   * credits the old plan for the days left in it and charges the new plan for the same days: an invoice when
   * that comes to more than nothing, a credit note on the period's invoice when it comes to less. Nothing
   * changes when the credit note cannot be issued.
   */
  changePlan(id: string, change: PlanChange): PlanChangeResult {
    const schedule = this.get(id);
    const customer = this.#deps.store.customers.get(schedule.customer_id);
    if (!customer) throw new NotFoundError("customer", schedule.customer_id);
    const effectiveOn = change.effective_on ?? toIsoDate(this.#deps.clock.now());
    const updated: RecurringSchedule = { ...schedule, lines: change.lines };
    const period = currentPeriod(schedule);
    if (period !== null && effectiveOn < period.start_on) {
      throw new ValidationError(`effective_on must not be before the current period, which started on ${period.start_on}`, "effective_on");
    }
    if (period === null || effectiveOn > period.end_on) {
      this.#deps.store.recurring.update(updated);
      return { schedule: updated, effective_on: effectiveOn, period: null, invoice: null, creditNote: null };
    }
    const currency = customer.currency;
    // Prorate by the days of the month the change falls in.
    const day = parseIsoDate(effectiveOn);
    const monthDays = new Date(Date.UTC(day.getUTCFullYear(), day.getUTCMonth() + 1, 0)).getUTCDate();
    const left = monthDays - day.getUTCDate() + 1;
    period.days = monthDays;
    const lines: ProrationLine[] = [];
    for (const [kind, plan] of [["credit", schedule.lines], ["charge", change.lines]] as const) {
      const priced = plan.map((line) => this.#price(line, currency));
      const amount = prorate(sum(priced.map((line) => line.full), currency), left, period.days);
      split(amount, priced.map((line) => line.full)).forEach((share, index) => {
        lines.push(prorationLine(kind, priced[index].description, share, effectiveOn, period.end_on, priced[index].tax_rate_id));
      });
    }
    const totals = computeTotals({
      invoice: {
        id: "proration", number: null, customer_id: customer.id, currency, status: "draft",
        lines: lines.map((line, index) => ({ id: `line${index}`, ...line })),
        memo: null, po_number: null, created_at: "", issued_on: null, due_on: null, paid_at: null, voided_at: null,
        marked_uncollectible_at: null,
      },
      taxRates: new TaxRateRepository(this.#deps.store).byId(),
      taxExempt: customer.tax_exempt,
      payments: [],
      creditNotes: [],
    });
    let invoice: Invoice | null = null;
    let creditNote: CreditNote | null = null;
    if (isNegative(totals.total)) {
      // Issued first: when the period's invoice cannot take it, nothing has changed yet.
      creditNote = this.#creditNotes.issue({
        invoice_id: schedule.last_invoice_id ?? "",
        amount: toDecimalString(negate(totals.total)),
        reason: `Plan change on ${effectiveOn}`,
      });
    } else if (isPositive(totals.total)) {
      const draft = this.#invoices.create({
        customer_id: customer.id,
        lines: lines.map((line) => ({ ...line, product_id: null })),
        memo: `Plan change on ${effectiveOn}`,
        po_number: null,
      });
      invoice = schedule.auto_finalize ? this.#invoices.finalize(draft.id) : draft;
    }
    this.#deps.store.recurring.update(updated);
    this.#events.record("recurring.plan_changed", schedule.id, {
      effective_on: effectiveOn,
      invoice: invoice?.id ?? null,
      credit_note: creditNote?.id ?? null,
    });
    return { schedule: updated, effective_on: effectiveOn, period: { ...period, days_left: left }, invoice, creditNote };
  }

  #price(line: NewLine, currency: string): PricedLine {
    let { description, unit_price: unitPrice, tax_rate_id: taxRateId } = line;
    const productId = line.product_id ?? null;
    if (productId !== null) {
      const product = this.#deps.store.products.get(productId);
      if (!product) throw new ValidationError(`No such product: ${productId}`, "lines");
      description ??= product.name;
      unitPrice ??= product.prices[currency] ?? null;
      taxRateId ??= product.tax_rate_id;
    }
    if (description === null || unitPrice === null) throw new ValidationError("A line needs a description and a unit price, or a product", "lines");
    return { description, full: lineNet({ id: "", description, quantity: line.quantity, unit_price: unitPrice, tax_rate_id: taxRateId }, currency), tax_rate_id: taxRateId };
  }

  /**
   * Makes every invoice that is due on or before `asOf`. A schedule that fell behind catches up one
   * invoice per missed period, oldest first, and a schedule past its end date stops.
   */
  run(asOf: string): RunResult[] {
    const results: RunResult[] = [];
    for (const original of this.#deps.store.recurring.all()) {
      let schedule = original;
      while (schedule.active && schedule.next_run_on <= asOf) {
        if (schedule.end_on !== null && schedule.next_run_on > schedule.end_on) {
          schedule = { ...schedule, active: false };
          break;
        }
        const invoice = this.#invoice(schedule);
        schedule = {
          ...schedule,
          last_invoice_id: invoice.id,
          next_run_on: addMonths(schedule.next_run_on, monthsIn(schedule.interval), schedule.anchor_day),
        };
        results.push({ schedule, invoice });
      }
      if (schedule !== original) this.#deps.store.recurring.update(schedule);
    }
    return results;
  }

  #invoice(schedule: RecurringSchedule): Invoice {
    const period = `Period from ${schedule.next_run_on}`;
    const draft = this.#invoices.create({
      customer_id: schedule.customer_id,
      lines: schedule.lines,
      memo: schedule.memo === null ? period : `${schedule.memo}\n${period}`,
      po_number: null,
    });
    const invoice = schedule.auto_finalize ? this.#invoices.finalize(draft.id) : draft;
    this.#events.record("recurring.invoiced", schedule.id, { invoice: invoice.id, run_on: schedule.next_run_on });
    return invoice;
  }
}
