/**
 * Something that happened to a record, kept so that integrations can catch up by polling /v1/events and
 * so that support can see what happened to an invoice. Events are never changed or deleted.
 */
export const EVENT_TYPES = [
  "customer.created",
  "customer.updated",
  "customer.archived",
  "tax_rate.created",
  "invoice.created",
  "invoice.finalized",
  "invoice.paid",
  "invoice.voided",
  "invoice.marked_uncollectible",
  "invoice.sent",
  "invoice.reminded",
  "payment.recorded",
  "credit_note.issued",
  "credit_note.voided",
  "recurring.invoiced",
] as const;

export type EventType = (typeof EVENT_TYPES)[number];

export interface LedgerEvent {
  id: string;
  type: EventType;
  /** The id of the record the event is about. */
  subject: string;
  data: Record<string, unknown>;
  created_at: string;
}

export function isEventType(text: string): text is EventType {
  return (EVENT_TYPES as readonly string[]).includes(text);
}
