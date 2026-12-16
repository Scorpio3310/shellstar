import { minorDigits, isSupportedCurrency } from "../money/currency.ts";
import { isIsoDate } from "../util/dates.ts";
import { INVOICE_STATUSES } from "./invoice.ts";
import type { Invoice } from "./invoice.ts";
import type { InvoiceTotals } from "./totals.ts";

/** What a compiled query needs to know about an invoice beyond the record itself. */
export interface QueryContext {
  /** Today in UTC, by the service clock. */
  today: string;
  customerName(invoice: Invoice): string;
  totals(invoice: Invoice): InvoiceTotals;
}

export type InvoicePredicate = (invoice: Invoice) => boolean;

/** Thrown for a query that can't be read; `at` is the character (from 0) where the problem is. */
export class InvalidQuery extends Error {
  readonly at: number;
  constructor(at: number, message: string) {
    super(message);
    this.name = "InvalidQuery";
    this.at = at;
  }
}

const SPACE = " ";
const QUOTE = '"';
const BACKSLASH = "\\";

/** Reads a query one character at a time. */
class Scanner {
  readonly text: string;
  pos = 0;

  constructor(text: string) {
    this.text = text;
  }

  get done(): boolean {
    return this.pos >= this.text.length;
  }

  get char(): string | undefined {
    return this.text[this.pos];
  }

  skipSpaces(): void {
    while (this.char === SPACE) this.pos += 1;
  }

  /** The body of a quoted string; the scanner stands on its opening quote. */
  quoted(): string {
    const opening = this.pos;
    this.pos += 1;
    const parts: string[] = [];
    for (;;) {
      const c = this.char;
      if (c === undefined) throw new InvalidQuery(opening, "quote not closed");
      if (c === QUOTE) break;
      if (c === BACKSLASH) {
        const escaped = this.text[this.pos + 1];
        if (escaped !== QUOTE && escaped !== BACKSLASH) throw new InvalidQuery(this.pos, 'only \\" and \\\\ may follow a backslash');
        parts.push(escaped);
        this.pos += 2;
      } else {
        parts.push(c);
        this.pos += 1;
      }
    }
    this.pos += 1;
    if (!this.done && this.char !== SPACE) throw new InvalidQuery(this.pos, "expected a space after the closing quote");
    return parts.join("");
  }

  /** Plain characters up to a space, the end, or (when asked) a colon. */
  bare(untilColon: boolean): string {
    const from = this.pos;
    while (!this.done && this.char !== SPACE && !(untilColon && this.char === ":")) {
      if (this.char === QUOTE) throw new InvalidQuery(this.pos, "unexpected quote");
      this.pos += 1;
    }
    return this.text.slice(from, this.pos);
  }
}

const has = (value: string | null, needle: string) => value !== null && value.toLocaleLowerCase("en").includes(needle.toLocaleLowerCase("en"));

/** -1, 0 or 1: an amount in minor units of a currency against a plain decimal, both exact. */
function compareAmount(minor: number, currency: string, decimal: string): number {
  const [whole, fraction = ""] = decimal.split(".");
  const digits = minorDigits(currency);
  const scale = Math.max(digits, fraction.length);
  const left = BigInt(minor) * 10n ** BigInt(scale - digits);
  const right = BigInt(whole + fraction) * 10n ** BigInt(scale - fraction.length);
  return left === right ? 0 : left < right ? -1 : 1;
}

type Builder = (value: string, ctx: QueryContext) => InvoicePredicate | string;

/** Each field: a predicate for a value, or the reason the value makes no sense. */
const FIELDS: Record<string, Builder> = {
  status: (value) => ((INVOICE_STATUSES as readonly string[]).includes(value) ? (invoice) => invoice.status === value : `no such status: ${value}`),
  is: (value, ctx) => {
    const owing = (invoice: Invoice) => invoice.status === "open" || invoice.status === "uncollectible";
    if (value === "overdue") return (invoice) => invoice.status === "open" && invoice.due_on !== null && invoice.due_on < ctx.today;
    if (value === "unpaid") return owing;
    if (value === "partly_paid") {
      return (invoice) => {
        if (!owing(invoice)) return false;
        const totals = ctx.totals(invoice);
        return totals.paid.minor > 0 && totals.due.minor > 0;
      };
    }
    return `is: knows overdue, unpaid and partly_paid, not ${value}`;
  },
  customer: (value, ctx) => (invoice) => has(ctx.customerName(invoice), value),
  number: (value) => (invoice) => has(invoice.number, value),
  po: (value) => (invoice) => has(invoice.po_number, value),
  currency: (value) => {
    const code = value.toUpperCase();
    return isSupportedCurrency(code) ? (invoice) => invoice.currency === code : `not a currency we invoice in: ${value}`;
  },
  total: (value, ctx) => {
    const match = /^(<=|>=|<|>)?(\d+(?:\.\d+)?)$/.exec(value);
    if (!match) return `total: wants a number, optionally after <, <=, > or >=: ${value}`;
    const [, op = "", amount] = match;
    const accept: Record<string, (order: number) => boolean> = {
      "": (order) => order === 0,
      "<": (order) => order < 0,
      "<=": (order) => order <= 0,
      ">": (order) => order > 0,
      ">=": (order) => order >= 0,
    };
    return (invoice) => {
      const total = ctx.totals(invoice).total;
      return accept[op](compareAmount(total.minor, total.currency, amount));
    };
  },
  issued: (value) => dateRange(value, (invoice) => invoice.issued_on),
  due: (value) => dateRange(value, (invoice) => invoice.due_on),
};

function dateRange(value: string, dateOf: (invoice: Invoice) => string | null): InvoicePredicate | string {
  let from: string;
  let to: string;
  const dots = value.indexOf("..");
  if (dots < 0) {
    from = to = value;
  } else {
    from = value.slice(0, dots);
    to = value.slice(dots + 2);
  }
  if (from === "" && to === "") return "a date range needs at least one date";
  for (const date of [from, to]) if (date !== "" && !isIsoDate(date)) return `not a date (YYYY-MM-DD): ${date}`;
  if (from !== "" && to !== "" && from > to) return `${from} is after ${to}`;
  return (invoice) => {
    const date = dateOf(invoice);
    if (date === null) return false;
    return (from === "" || date >= from) && (to === "" || date <= to);
  };
}

/**
 * Turns a search query into a test for invoices, reading it once from left to right: every term is checked
 * as it is read, so the first problem from the left is the one reported.
 */
export function compileQuery(text: string, ctx: QueryContext): InvoicePredicate {
  const scan = new Scanner(text);
  const tests: InvoicePredicate[] = [];
  for (scan.skipSpaces(); !scan.done; scan.skipSpaces()) {
    let not = false;
    if (scan.char === "-") {
      const next = scan.text[scan.pos + 1];
      if (next === undefined || next === SPACE) throw new InvalidQuery(scan.pos, "nothing after -");
      not = true;
      scan.pos += 1;
    }
    let test: InvoicePredicate;
    const termAt = scan.pos;
    if (scan.char === QUOTE) {
      const phrase = scan.quoted();
      if (phrase === "") throw new InvalidQuery(termAt, "empty phrase");
      test = anyText(phrase, ctx);
    } else {
      const head = scan.bare(true);
      if (scan.char !== ":") {
        test = anyText(head, ctx);
      } else {
        const build = Object.hasOwn(FIELDS, head) ? FIELDS[head] : undefined;
        if (build === undefined) throw new InvalidQuery(termAt, `no field called ${JSON.stringify(head)}`);
        scan.pos += 1;
        const valueAt = scan.pos;
        const value = scan.char === QUOTE ? scan.quoted() : scan.bare(false);
        if (value === "") throw new InvalidQuery(valueAt, `${head}: is missing its value`);
        const built = build(value, ctx);
        if (typeof built === "string") throw new InvalidQuery(valueAt, built);
        test = built;
      }
    }
    tests.push(not ? (invoice) => !test(invoice) : test);
  }
  return (invoice) => tests.every((test) => test(invoice));
}

function anyText(text: string, ctx: QueryContext): InvoicePredicate {
  return (invoice) => has(invoice.number, text) || has(ctx.customerName(invoice), text) || has(invoice.po_number, text);
}

/** The context the service gives a query: its own clock, and the customer and totals of each invoice. */
export function serviceQueryContext(services: {
  deps: { clock: { now(): Date } };
  customers: { get(id: string): { name: string } };
  invoices: { totalsFor(invoice: Invoice): InvoiceTotals };
}): QueryContext {
  const names = new Map<string, string>();
  return {
    today: services.deps.clock.now().toISOString().slice(0, 10),
    customerName(invoice) {
      let name = names.get(invoice.customer_id);
      if (name === undefined) {
        name = services.customers.get(invoice.customer_id).name;
        names.set(invoice.customer_id, name);
      }
      return name;
    },
    totals: (invoice) => services.invoices.totalsFor(invoice),
  };
}
