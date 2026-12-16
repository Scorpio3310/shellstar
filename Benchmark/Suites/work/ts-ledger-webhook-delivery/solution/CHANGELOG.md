# Changelog

## 4.2.3 (unreleased)

- Fixed: when two runs of the webhook dispatcher overlapped, a delivery could be sent twice, and an endpoint
  could get two requests at once. A run now takes an endpoint for as long as it sends to it, and reads each
  delivery again before sending it.
- Fixed: a failing delivery was given up after seven tries, without the last retry a day later.
- Fixed: `Retry-After` was never read, since header names arrive in lower case.
- Fixed: an endpoint that answered `410 Gone` was retried until its delivery ran out of tries. It is now
  disabled at once, and nothing more is sent to it, also by a run that is under way; nor to an endpoint
  that is disabled or deleted while a run is under way.

## 4.2.2 (2026-12-10)

- Webhooks: `ledger serve` sends the deliveries that are due itself, every `webhook_interval_seconds` (15 by
  default), so cron is no longer needed for them.
- Webhooks: endpoints are sent to in parallel, so a slow endpoint no longer holds up the others. Each
  endpoint still gets one request at a time, oldest first.
- Webhooks: a `429` or `503` answer with `Retry-After` is retried no sooner than it asks, up to 24 hours.
- Webhooks: an endpoint that answers `410 Gone` is disabled, and its pending deliveries fail.
- A `Sender` answers with the status and the headers (`SendResult`), not just the status.

## 4.2.1 (2026-12-09)

- Fixed: a period report run without dates covered the calendar year to `as_of` but named the file
  after today.
- Fixed: the text table of a report with no rows printed a totals line of zeros.
- Fixed: `ledger report layout --reset` left the data file unsaved.
- `GET /v1/reports/:id/layouts` lists the layouts saved for a report.

## 4.2.0 (2026-11-30): the column refactor

Every report now describes its columns in one place instead of each writer spelling out its own header
row, and the columns a report shows can be chosen.

- Column registry (`src/reports/columns/`): every column of every report has an id, a header and a kind,
  and shared columns such as `customer_name` or `due_date` mean the same everywhere. A report names its
  default columns and the optional ones a layout may add.
- Column layouts: the account and each customer can reorder, hide and add columns per report
  (`PUT /v1/reports/:id/layouts/:scope`, `ledger report layout`). A run for one customer uses their
  layout, else the account's. JSON, CSV, text and HTML all follow the layout.
- Rows are positional, in the report's own order of columns, and the CSV writer takes each cell through
  the layout rather than building a record per row: a year's aged receivables for 40,000 invoices
  exports in a third of the time and a fifth of the memory.
- Breaking: CSV headings are column ids (`due_date`, `amount_due`), no longer the headers of 4.1.3
  (`Due`, `Amount due`). Imports that matched on the old headings need updating.
- Breaking: Aged Receivables' `due` column is now `due_date`, as in every other report.
- New reports: invoice register, uncollectible invoices, collections by month, DSO by month, recurring
  revenue, payments by method, price list, cash forecast, invoices by state, customer activity, top
  customers, days to pay, credits by reason.
- Saved reports (`/v1/saved_reports`, `ledger report saved`), with periods relative to the day they run.
- Report subscriptions: saved reports sent daily, weekly or monthly. `ledger report deliver` makes the
  deliveries that are due; a mail worker reads them from `/v1/report_deliveries`.
- `GET /v1/dashboard`: balances, DSO, invoicing, collections and top customers per currency, taken from
  the reports.
- HTML output (`format=html`), and CSV with `delimiter=semicolon|tab` and a byte order mark.
- `as_of` means the end of that day: payments, credit notes, voids and write-offs after it do not count.
- Data files gain `column_preferences`, `saved_reports`, `report_subscriptions` and `report_deliveries`;
  older files open as they are.

## 4.1.3 (2026-11-27)

- Reports: aged receivables (by invoice and by customer), open invoices, customer balances, sales by
  customer and by product, tax summary, revenue by month, payments received and credit notes, under
  `GET /v1/reports/:id` as JSON, CSV or text, and `ledger report`. Columns are fixed for now.

## 4.1.2 (2026-11-24)

- Fixed: `PATCH /v1/invoices/:id` with `lines` kept the old line ids, so removing a line right after
  could remove the wrong one.
- Fixed: the HTML invoice escaped the PO number twice.
- Fixed: `ledger import customers` reported line numbers one too low after a blank line.

## 4.1.1 (2026-10-30)

- Fixed: a recurring schedule that started on the 31st skipped February.
- Fixed: rate limiting counted `/health`.
- Statements leave out void invoices.

## 4.1.0 (2026-10-06)

- Products: a name, prices per currency and a default tax rate; an invoice line can name a product.
- Webhooks: endpoints, signed deliveries, retries for two days, `ledger webhooks deliver`.
- `Idempotency-Key` on every `POST`.
- Rate limits per API key (`rate_limit_per_minute`).
- `POST /v1/invoices/:id/duplicate`.
- `POST /v1/reminders/send` and `ledger reminders --send`: reminders go to the outbox, once per level.

## 4.0.0 (2026-06-15)

- Breaking: amounts in the API are decimal strings, never JSON numbers.
- Breaking: every list is paged with `page` and `per_page` and returns `{data, page, per_page, total}`.
- Breaking: `terms_days` is now `payment_terms_days`. Data files from 3.x are migrated as they are read.
- New currencies: CHF, SEK, NOK, DKK, PLN, CZK, JPY and KWD.
- Customer locales: amounts and dates in rendered invoices, emails and reminders follow the customer's.
- Recurring invoices, statements, events (`GET /v1/events`), credit note numbers.
- Runs TypeScript directly on Node 22.18; the build step and every dependency are gone.

## 3.4.0 (2026-02-10)

- Payment links signed with HMAC-SHA256.
- CSV exports defuse text that spreadsheets would run as formulas.

## 3.3.0 (2025-11-18)

- Reminders: gentle, firm and final.
- Instalment plans.

## 3.0.0 (2025-05-02)

- First release of the HTTP API.
