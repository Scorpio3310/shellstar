/** An email the service has composed. Delivery is someone else's job: a worker reads the outbox. */
export interface OutboxMessage {
  id: string;
  invoice_id: string;
  to: string;
  subject: string;
  text: string;
  html: string;
  created_at: string;
}
