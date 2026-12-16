import { ConflictError, NotFoundError, ValidationError } from "../util/errors.ts";
import { toIsoDate } from "../util/dates.ts";
import { asInput, nested, optionalDate, rejectUnknown, requireArray } from "../validation/fields.ts";
import { parseLine } from "../invoices/validation.ts";
import type { NewLine } from "../invoices/validation.ts";
import { lineNet } from "../invoices/totals.ts";
import { isPayable } from "../invoices/lifecycle.ts";
import { money, toDecimalString } from "../money/money.ts";
import type { Money } from "../money/money.ts";
import { taxFor } from "../tax/tax.ts";
import type { InvoiceService } from "../invoices/service.ts";
import type { Invoice } from "../invoices/invoice.ts";
import type { CreditNoteService } from "../credit-notes/service.ts";
import type { CreditNote } from "../credit-notes/credit-note.ts";
import type { Deps } from "../deps.ts";
import type { RecurringSchedule } from "./schedule.ts";

/** What a client asks for: the schedule's next lines, from a day on. */
export interface PlanChangeRequest {
  lines: NewLine[];
  effectiveOn?: string;
}

export interface ProratedPeriod {
  start_on: string;
  end_on: string;
  days: number;
  days_left: number;
}

export interface PlanChangeOutcome {
  schedule: RecurringSchedule;
  effectiveOn: string;
  period: ProratedPeriod | null;
  invoice: Invoice | null;
  creditNote: CreditNote | null;
}

export function readPlanChange(body: unknown): PlanChangeRequest {
  const input = asInput(body);
  rejectUnknown(input, ["lines", "effective_on"]);
  const raw = requireArray(input, "lines", 50);
  const lines = raw.map((entry, index) => nested(`lines[${index}]`, () => parseLine(entry)));
  if (lines.length === 0) throw new ValidationError("A schedule needs at least one line", "lines");
  const effectiveOn = optionalDate(input, "effective_on");
  return effectiveOn === undefined ? { lines } : { lines, effectiveOn };
}

const DAY_MS = 86_400_000;

function utc(date: string): number {
  return Date.parse(`${date}T00:00:00Z`);
}

function fromUtc(ms: number): string {
  return new Date(ms).toISOString().slice(0, 10);
}

/** The run date `months` months before `date`, on the schedule's anchor day or the month's last day. */
function monthsBefore(date: string, months: number, anchor: number): string {
  const [year, month] = date.split("-").map(Number);
  let y = year;
  let m = month - 1 - months;
  while (m < 0) {
    m += 12;
    y -= 1;
  }
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return fromUtc(Date.UTC(y, m, Math.min(anchor, last)));
}

/** n / d rounded half up, for n >= 0 and d > 0. */
function halfUp(n: bigint, d: bigint): bigint {
  return (2n * n + d) / (2n * d);
}

/**
 * Splits `total` minor units over parts weighted by `weights`: floors first, then one unit each to the largest
 * remainders, earlier parts first among equal remainders.
 */
function largestRemainder(total: bigint, weights: readonly bigint[]): bigint[] {
  const whole = weights.reduce((a, b) => a + b, 0n);
  if (whole === 0n) return weights.map(() => 0n);
  const shares = weights.map((w) => (total * w) / whole);
  const order = weights
    .map((w, index) => ({ index, rest: (total * w) % whole }))
    .filter((entry) => weights[entry.index] > 0n)
    .sort((a, b) => (a.rest === b.rest ? a.index - b.index : a.rest > b.rest ? -1 : 1));
  let spare = total - shares.reduce((a, b) => a + b, 0n);
  for (let i = 0; spare > 0n; i = (i + 1) % order.length) {
    shares[order[i].index] += 1n;
    spare -= 1n;
  }
  return shares;
}

interface Priced {
  description: string;
  amount: Money;
  taxRateId: string | null;
}

interface DraftLine {
  description: string;
  quantity: string;
  unit_price: string;
  tax_rate_id: string | null;
  product_id: null;
}

/** Plan changes for recurring schedules, with the rest of the invoiced period prorated. */
export class PlanChangeService {
  readonly #deps: Deps;
  readonly #invoices: InvoiceService;
  readonly #creditNotes: CreditNoteService;

  constructor(deps: Deps, invoices: InvoiceService, creditNotes: CreditNoteService) {
    this.#deps = deps;
    this.#invoices = invoices;
    this.#creditNotes = creditNotes;
  }

  change(scheduleId: string, request: PlanChangeRequest): PlanChangeOutcome {
    const { store } = this.#deps;
    const schedule = store.recurring.get(scheduleId);
    if (!schedule) throw new NotFoundError("recurring schedule", scheduleId);
    const customer = store.customers.get(schedule.customer_id);
    if (!customer) throw new NotFoundError("customer", schedule.customer_id);
    const effectiveOn = request.effectiveOn ?? toIsoDate(this.#deps.clock.now());
    const changed: RecurringSchedule = { ...schedule, lines: request.lines };

    let period: ProratedPeriod | null = null;
    if (schedule.last_invoice_id !== null) {
      const months = schedule.interval === "monthly" ? 1 : schedule.interval === "quarterly" ? 3 : 12;
      const start = monthsBefore(schedule.next_run_on, months, schedule.anchor_day);
      if (effectiveOn < start) {
        throw new ValidationError(`effective_on is before the current period, which began on ${start}`, "effective_on");
      }
      if (effectiveOn < schedule.next_run_on) {
        const next = utc(schedule.next_run_on);
        period = {
          start_on: start,
          end_on: fromUtc(next - DAY_MS),
          days: Math.round((next - utc(start)) / DAY_MS),
          days_left: Math.round((next - utc(effectiveOn)) / DAY_MS),
        };
      }
    }
    if (period === null) {
      store.recurring.update(changed);
      return { schedule: changed, effectiveOn, period, invoice: null, creditNote: null };
    }

    const current = period;
    const currency = customer.currency;
    const draftLines: DraftLine[] = [];
    let net = 0n;
    const prorated = (plan: readonly NewLine[], sign: 1n | -1n, label: string) => {
      const priced = plan.map((line) => this.#priced(line, currency));
      const full = priced.reduce((total, line) => total + BigInt(line.amount.minor), 0n);
      const share = halfUp(full * BigInt(current.days_left), BigInt(current.days));
      const parts = largestRemainder(share, priced.map((line) => BigInt(line.amount.minor)));
      priced.forEach((line, index) => {
        const amount = money(Number(sign * parts[index]), currency);
        const rate = customer.tax_exempt || line.taxRateId === null ? null : (store.taxRates.get(line.taxRateId) ?? null);
        net += BigInt(amount.minor) + BigInt(taxFor(amount, rate).minor);
        draftLines.push({
          description: `${label} ${line.description} from ${effectiveOn} to ${current.end_on}`,
          quantity: "1",
          unit_price: toDecimalString(amount),
          tax_rate_id: line.taxRateId,
          product_id: null,
        });
      });
    };
    prorated(schedule.lines, -1n, "Unused time on");
    prorated(request.lines, 1n, "Remaining time on");

    let invoice: Invoice | null = null;
    let creditNote: CreditNote | null = null;
    if (net < 0n) {
      const credit = money(Number(-net), currency);
      const target = schedule.last_invoice_id === null ? undefined : store.invoices.get(schedule.last_invoice_id);
      if (!target || !isPayable(target)) {
        throw new ConflictError("invoice_not_creditable", `The period's invoice takes no credit notes${target ? ` (it is ${target.status})` : ""}`);
      }
      const due = this.#invoices.totalsFor(target).due;
      if (credit.minor > due.minor) {
        throw new ConflictError("credit_exceeds_due", `At most ${toDecimalString(due)} ${currency} can be credited`);
      }
      creditNote = this.#creditNotes.issue({ invoice_id: target.id, amount: toDecimalString(credit), reason: `Plan change on ${effectiveOn}` });
    } else if (net > 0n) {
      const draft = this.#invoices.create({ customer_id: customer.id, lines: draftLines, memo: null, po_number: null });
      invoice = schedule.auto_finalize ? this.#invoices.finalize(draft.id) : draft;
    }
    store.recurring.update(changed);
    return { schedule: changed, effectiveOn, period, invoice, creditNote };
  }

  #priced(line: NewLine, currency: string): Priced {
    const product = line.product_id ? this.#deps.store.products.get(line.product_id) : undefined;
    if (line.product_id && !product) throw new ValidationError(`No such product: ${line.product_id}`, "lines");
    const description = line.description ?? product?.name ?? null;
    const unitPrice = line.unit_price ?? product?.prices[currency] ?? null;
    if (description === null || unitPrice === null) throw new ValidationError("A line needs a description and a unit price", "lines");
    const taxRateId = line.tax_rate_id ?? product?.tax_rate_id ?? null;
    const amount = lineNet({ id: "-", description, quantity: line.quantity, unit_price: unitPrice, tax_rate_id: taxRateId }, currency);
    return { description, amount, taxRateId };
  }
}
