import { compare as compareDecimal, isZero, parseDecimal } from "../money/decimal.ts";
import type { Decimal } from "../money/decimal.ts";
import { isSupportedCurrency } from "../money/currency.ts";
import { toDecimal } from "../money/money.ts";
import { inRange, isIsoDate } from "../util/dates.ts";
import { isStatus } from "./invoice.ts";
import type { Invoice, InvoiceStatus } from "./invoice.ts";
import type { InvoiceTotals } from "./totals.ts";

/**
 * The search language of `GET /v1/invoices?q=` and `ledger invoices list --query`: terms separated by
 * spaces, all of which must match. A term is `field:value` or a word or quoted phrase with no field, and a
 * `-` before it turns it around. See "Searching" in docs/api.md.
 */

export const NAMED = ["overdue", "unpaid", "partly_paid"] as const;
type Named = (typeof NAMED)[number];

type Comparison = "=" | ">" | ">=" | "<" | "<=";

export type Condition =
  | { kind: "status"; status: InvoiceStatus }
  | { kind: "is"; name: Named }
  | { kind: "customer" | "number" | "po" | "text"; text: string }
  | { kind: "currency"; currency: string }
  | { kind: "total"; comparison: Comparison; amount: Decimal }
  | { kind: "issued" | "due"; from: string | null; to: string | null };

export interface Term {
  negated: boolean;
  condition: Condition;
}

export interface InvoiceQuery {
  terms: Term[];
}

/** A query that can't be read. `position` counts the query's characters from 0. */
export class QuerySyntaxError extends Error {
  readonly position: number;

  constructor(message: string, position: number) {
    super(message);
    this.name = "QuerySyntaxError";
    this.position = position;
  }
}

const FIELDS = ["status", "is", "customer", "number", "po", "currency", "total", "issued", "due"] as const;
type Field = (typeof FIELDS)[number];

const isField = (name: string): name is Field => (FIELDS as readonly string[]).includes(name);
const NUMBER = /^\d+(?:\.\d+)?$/;
const MAX_DECIMALS = 12;

/**
 * Reads a query term by term, from left to right, and stops at the first problem. Terms are separated by
 * spaces; positions in a term are counted from the start of the whole query.
 */
export function parseInvoiceQuery(text: string): InvoiceQuery {
  const terms: Term[] = [];
  let offset = 0;
  for (const piece of text.split(" ")) {
    if (piece !== "") {
      try {
        terms.push(...readTerms(piece).terms);
      } catch (error) {
        if (error instanceof QuerySyntaxError) throw new QuerySyntaxError(error.message, error.position + offset);
        throw error;
      }
    }
    offset += piece.length + 1;
  }
  return { terms };
}

/** The terms in one piece of a query. */
function readTerms(text: string): InvoiceQuery {
  const terms: Term[] = [];
  let at = 0;

  const fail = (message: string, position: number): never => {
    throw new QuerySyntaxError(message, position);
  };

  /** A quoted string starting at `at`; leaves `at` after the closing quote. */
  const quoted = (): string => {
    const open = at;
    let value = "";
    at += 1;
    while (at < text.length) {
      const char = text[at];
      if (char === '"') {
        at += 1;
        if (at < text.length && text[at] !== " ") fail("a closing quote must be followed by a space or the end of the query", at);
        return value;
      }
      if (char === "\\") {
        const next = text[at + 1];
        if (next !== '"' && next !== "\\") fail('inside quotes, a backslash can only come before " or \\', at);
        value += next;
        at += 2;
        continue;
      }
      value += char;
      at += 1;
    }
    return fail("this quote is never closed", open);
  };

  /** An unquoted word from `at` up to a space, a colon (if `stopAtColon`) or the end. */
  const word = (stopAtColon: boolean): string => {
    const start = at;
    while (at < text.length && text[at] !== " " && !(stopAtColon && text[at] === ":")) {
      if (text[at] === '"') fail('a " can only open a quoted value', at);
      at += 1;
    }
    return text.slice(start, at);
  };

  while (true) {
    while (at < text.length && text[at] === " ") at += 1;
    if (at >= text.length) break;

    let negated = false;
    if (text[at] === "-") {
      negated = true;
      if (at + 1 >= text.length || text[at + 1] === " ") fail("a - must be followed by a term", at);
      at += 1;
    }

    const start = at;
    if (text[at] === '"') {
      const phrase = quoted();
      if (phrase === "") fail("an empty phrase matches nothing", start);
      terms.push({ negated, condition: { kind: "text", text: phrase } });
      continue;
    }

    const name = word(true);
    if (at >= text.length || text[at] !== ":") {
      terms.push({ negated, condition: { kind: "text", text: name } });
      continue;
    }
    if (!isField(name)) fail(`unknown field: ${name}`, start);
    at += 1;
    const valueAt = at;
    const value = text[at] === '"' ? quoted() : word(false);
    terms.push({ negated, condition: condition(name as Field, value, valueAt) });
  }
  return { terms };
}

function condition(field: Field, value: string, position: number): Condition {
  const fail = (message: string): never => {
    throw new QuerySyntaxError(message, position);
  };
  if (value === "") fail(`${field}: needs a value`);
  switch (field) {
    case "status":
      if (!isStatus(value)) fail(`unknown status: ${value}`);
      return { kind: "status", status: value as InvoiceStatus };
    case "is":
      if (!(NAMED as readonly string[]).includes(value)) fail(`is: takes ${NAMED.join(", ")}`);
      return { kind: "is", name: value as Named };
    case "currency": {
      const code = value.toUpperCase();
      if (!isSupportedCurrency(code)) fail(`unsupported currency: ${value}`);
      return { kind: "currency", currency: code };
    }
    case "total": {
      const operator = /^(>=|<=|>|<)?(.*)$/.exec(value)!;
      const number = operator[2];
      if (!NUMBER.test(number) || (number.split(".")[1] ?? "").length > MAX_DECIMALS) fail(`total: needs a number such as 1000 or 12.345, not ${value}`);
      return { kind: "total", comparison: (operator[1] ?? "=") as Comparison, amount: parseDecimal(number) };
    }
    case "issued":
    case "due": {
      const parts = value.split("..");
      if (parts.length > 2) fail(`${field}: a date or a range such as 2026-03-01..2026-03-31`);
      const [from, to] = parts.length === 1 ? [parts[0], parts[0]] : parts;
      if (from === "" && to === "") fail(`${field}: a range needs a date at one end at least`);
      for (const date of [from, to]) {
        if (date !== "" && !isIsoDate(date)) fail(`${field}: not a date, YYYY-MM-DD: ${date}`);
      }
      if (from !== "" && to !== "" && from > to) fail(`${field}: the range starts after it ends`);
      return { kind: field, from: from === "" ? null : from, to: to === "" ? null : to };
    }
    default:
      return { kind: field, text: value };
  }
}

/** What a term can be checked against: the invoice and what follows from it. */
export interface InvoiceFacts {
  invoice: Invoice;
  customerName: string;
  totals: InvoiceTotals;
  /** The service clock's date, in UTC. */
  today: string;
}

const contains = (haystack: string | null, needle: string) => haystack !== null && haystack.toLowerCase().includes(needle.toLowerCase());

function holds(condition: Condition, facts: InvoiceFacts): boolean {
  const { invoice, totals } = facts;
  const owing = invoice.status === "open" || invoice.status === "uncollectible";
  switch (condition.kind) {
    case "status":
      return invoice.status === condition.status;
    case "is":
      if (condition.name === "overdue") return invoice.status === "open" && invoice.due_on !== null && invoice.due_on < facts.today;
      if (condition.name === "unpaid") return owing;
      return owing && !isZero(toDecimal(totals.paid)) && !isZero(toDecimal(totals.due));
    case "customer":
      return contains(facts.customerName, condition.text);
    case "number":
      return contains(invoice.number, condition.text);
    case "po":
      return contains(invoice.po_number, condition.text);
    case "text":
      return contains(invoice.number, condition.text) || contains(facts.customerName, condition.text) || contains(invoice.po_number, condition.text);
    case "currency":
      return invoice.currency === condition.currency;
    case "total": {
      // Exact: the total's own decimals against the number as written, never rounded to the currency.
      const order = compareDecimal(toDecimal(totals.total), condition.amount);
      switch (condition.comparison) {
        case "=":
          return order === 0;
        case ">":
          return order > 0;
        case ">=":
          return order >= 0;
        case "<":
          return order < 0;
        case "<=":
          return order <= 0;
      }
      return false;
    }
    case "issued":
    case "due": {
      const date = condition.kind === "issued" ? invoice.issued_on : invoice.due_on;
      return date !== null && inRange(date, condition.from, condition.to);
    }
  }
}

/** Whether an invoice matches every term of the query. */
export function matchesQuery(query: InvoiceQuery, facts: InvoiceFacts): boolean {
  return query.terms.every((term) => holds(term.condition, facts) !== term.negated);
}
