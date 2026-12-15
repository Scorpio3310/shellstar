/**
 * One report sent to one person: what a subscription made when it was due. The body is the rendered report
 * itself, CSV, text, HTML or JSON; a CSV goes as an attachment named `file_name`. A worker that reads
 * `GET /v1/report_deliveries` sends them, as the outbox's worker sends invoices and reminders.
 */
export interface ReportDelivery {
  id: string;
  subscription_id: string;
  saved_report_id: string;
  report: string;
  to: string;
  subject: string;
  content_type: string;
  file_name: string | null;
  body: string;
  created_at: string;
}
