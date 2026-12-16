/**
 * Calendar dates are kept as ISO strings, `YYYY-MM-DD`, and instants as full ISO timestamps in UTC.
 * Due dates and export ranges are calendar dates in UTC; nothing here looks at the local time zone.
 */

const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
const DAY = 24 * 60 * 60 * 1000;

export function isIsoDate(text: string): boolean {
  const match = DATE.exec(text);
  if (!match) return false;
  const [, y, m, d] = match;
  const date = new Date(Date.UTC(Number(y), Number(m) - 1, Number(d)));
  return date.getUTCFullYear() === Number(y) && date.getUTCMonth() === Number(m) - 1 && date.getUTCDate() === Number(d);
}

export function parseIsoDate(text: string): Date {
  if (!isIsoDate(text)) throw new RangeError(`not a date: ${text}`);
  return new Date(`${text}T00:00:00.000Z`);
}

export function toIsoDate(date: Date): string {
  return date.toISOString().slice(0, 10);
}

export function toIsoInstant(date: Date): string {
  return date.toISOString();
}

/** The calendar date of an instant, in UTC. */
export function dateOf(instant: string): string {
  return instant.slice(0, 10);
}

export function addDays(isoDate: string, days: number): string {
  return toIsoDate(new Date(parseIsoDate(isoDate).getTime() + days * DAY));
}

/** Whole days from `from` to `to`; negative when `to` is earlier. */
export function daysBetween(from: string, to: string): number {
  return Math.round((parseIsoDate(to).getTime() - parseIsoDate(from).getTime()) / DAY);
}

export function compareDates(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

/** Whether `date` lies in the range; either end may be open. Both ends are included. */
export function inRange(date: string, from: string | null, to: string | null): boolean {
  if (from !== null && date < from) return false;
  if (to !== null && date > to) return false;
  return true;
}

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** A date for people, as on a printed invoice: `31 Jan 2027`. The same in every locale on purpose. */
export function longDate(isoDate: string): string {
  const date = parseIsoDate(isoDate);
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
}

function daysInMonth(year: number, monthIndex: number): number {
  return new Date(Date.UTC(year, monthIndex + 1, 0)).getUTCDate();
}

/**
 * The date `months` months on, on day `anchorDay` of that month, or on its last day when the month is
 * shorter: from 2026-01-31 one month on is 2026-02-28, and with anchor 31 the month after is 2026-03-31.
 */
export function addMonths(isoDate: string, months: number, anchorDay = parseIsoDate(isoDate).getUTCDate()): string {
  const date = parseIsoDate(isoDate);
  const total = date.getUTCFullYear() * 12 + date.getUTCMonth() + months;
  const year = Math.floor(total / 12);
  const month = total % 12;
  const day = Math.min(anchorDay, daysInMonth(year, month));
  return toIsoDate(new Date(Date.UTC(year, month, day)));
}
