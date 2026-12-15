import { add, zero } from "../../money/money.ts";
import type { Money } from "../../money/money.ts";
import { addDays, parseIsoDate } from "../../util/dates.ts";
import { makeRow } from "../report.ts";
import type { ReportDefinition, ReportRow } from "../report.ts";
import { column } from "../columns/column.ts";
import { CURRENCY, INVOICES } from "../columns/common.ts";

/** How far ahead the forecast looks, in weeks from the one the report's date falls in. */
export const FORECAST_WEEKS = 13;

const WEEK = column("week", "Week", "text", "overdue, then the week the invoices fall due in, as its Monday (2026-04-06), then later.");
const WEEK_STARTING = column("week_starting", "From", "date", "The week's Monday; empty for the overdue and later rows.");
const WEEK_ENDING = column("week_ending", "To", "date", "The week's Sunday; empty for the overdue and later rows.");
const EXPECTED = column("expected", "Expected", "amount", "What falls due in the week, as owed at the end of the report's date.");
const RUNNING_TOTAL = column("running_total", "Running total", "amount", "Expected receipts up to the end of the row, in the currency.");

/** The Monday of the week a date falls in. Weeks run Monday to Sunday, as ISO 8601 has them. */
export function mondayOf(isoDate: string): string {
  const weekday = parseIsoDate(isoDate).getUTCDay();
  return addDays(isoDate, -((weekday + 6) % 7));
}

interface Slot {
  key: string;
  starting: string | null;
  invoices: number;
  expected: Money;
}

/**
 * When money owed should come in: what each open invoice still owes on the report's date, by the week it
 * falls due. Invoices already past due come first, as one "overdue" row; anything due after the
 * forecast's thirteen weeks is one "later" row. Invoices written off as uncollectible are left out. Weeks with nothing due are left out. One block per
 * currency, in currency order, with a running total down each block.
 */
export const cashForecast: ReportDefinition = {
  id: "cash-forecast",
  title: "Cash forecast",
  description: `What customers owe, by the week it falls due, for the next ${FORECAST_WEEKS} weeks.`,
  params: ["as_of", "customer", "currency"],
  columns: [CURRENCY.id, WEEK.id, WEEK_STARTING.id, INVOICES.id, EXPECTED.id, RUNNING_TOTAL.id],
  optional: [WEEK_ENDING.id],
  totals: [INVOICES.id, EXPECTED.id],
  ownColumns: [WEEK, WEEK_STARTING, WEEK_ENDING, EXPECTED, RUNNING_TOTAL],
  rows(source, params): ReportRow[] {
    const firstWeek = mondayOf(params.asOf);
    const horizon = addDays(firstWeek, FORECAST_WEEKS * 7);
    const blocks = new Map<string, Map<string, Slot>>();
    for (const invoice of source.receivables(params)) {
      // Written off is written off: nobody plans on that money, even if a payment might still turn up.
      if (source.writtenOffBy(invoice, params.asOf)) continue;
      const dueOn = invoice.due_on ?? invoice.issued_on!;
      const due = source.amountsOn(invoice.id, params.asOf).due;
      let key: string;
      let starting: string | null = null;
      if (dueOn < params.asOf) key = "overdue";
      else if (dueOn >= horizon) key = "later";
      else {
        starting = mondayOf(dueOn);
        key = starting;
      }
      const block = blocks.get(invoice.currency) ?? new Map<string, Slot>();
      const slot = block.get(key) ?? { key, starting, invoices: 0, expected: zero(invoice.currency) };
      slot.invoices += 1;
      slot.expected = add(slot.expected, due);
      block.set(key, slot);
      blocks.set(invoice.currency, block);
    }
    const rows: ReportRow[] = [];
    for (const currency of [...blocks.keys()].sort()) {
      const slots = [...blocks.get(currency)!.values()].sort((a, b) => order(a) - order(b) || (a.key < b.key ? -1 : 1));
      let running = zero(currency);
      for (const slot of slots) {
        running = add(running, slot.expected);
        rows.push(
          makeRow(cashForecast, {
            currency,
            week: slot.key,
            week_starting: slot.starting,
            week_ending: slot.starting === null ? null : addDays(slot.starting, 6),
            invoices: slot.invoices,
            expected: slot.expected,
            running_total: running,
          }),
        );
      }
    }
    return rows;
  },
};

function order(slot: Slot): number {
  if (slot.key === "overdue") return 0;
  if (slot.key === "later") return 2;
  return 1;
}
