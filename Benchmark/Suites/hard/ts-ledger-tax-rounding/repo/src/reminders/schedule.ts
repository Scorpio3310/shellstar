/**
 * How firmly to remind a customer, by days past the due date: a friendly note in the first two weeks, a
 * firmer one until day 30, then a final notice before the invoice goes to collections.
 */
export type ReminderLevel = "gentle" | "firm" | "final";

export function reminderLevel(daysOverdue: number): ReminderLevel | null {
  if (daysOverdue < 1) return null;
  if (daysOverdue < 14) return "gentle";
  if (daysOverdue < 30) return "firm";
  return "final";
}
