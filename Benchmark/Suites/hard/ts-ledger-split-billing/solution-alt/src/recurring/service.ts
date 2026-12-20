import { ConflictError, NotFoundError, ValidationError } from "../util/errors.ts";
import { addMonths, parseIsoDate, toIsoInstant } from "../util/dates.ts";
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
import { checkLines } from "../invoices/pricing.ts";
import type { Customer } from "../customers/customer.ts";
import type { Invoice } from "../invoices/invoice.ts";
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
  const lines = requireArray(input, "lines", 50).map((raw, index) => nested(`lines[${index}]`, () => parseLine(raw)));
  if (lines.length === 0) throw new ValidationError("A schedule needs at least one line", "lines");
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

export interface RunResult {
  schedule: RecurringSchedule;
  invoice: Invoice;
}

export class RecurringService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly #events: EventLog;

  constructor(deps: Deps, invoices: InvoiceService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.#events = new EventLog(deps);
  }

  create(input: NewSchedule): RecurringSchedule {
    const customer = this.#deps.store.customers.get(input.customer_id);
    if (!customer) throw new ValidationError(`No such customer: ${input.customer_id}`, "customer");
    if (customer.archived_at !== null) throw new ConflictError("customer_archived", `Customer ${customer.id} is archived`);
    this.#refuseBadLines(customer, input.lines);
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

  /** A line its first invoice would refuse is refused now, with the error that invoice would give. Kept as sent. */
  #refuseBadLines(customer: Customer, lines: readonly NewLine[]): void {
    checkLines(this.#deps, lines, customer.currency);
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
