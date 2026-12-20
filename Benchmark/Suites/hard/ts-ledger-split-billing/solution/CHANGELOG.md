# Changelog

## Unreleased

- Fixed: a recurring schedule could be made with a product that is not sold or a tax rate that is not in
  use, and its run then failed. Its lines are now checked when it is made, as an invoice's are.
- Internal: `InvoiceService` hands its work to `InvoiceReader`, `InvoiceDrafts` and `InvoiceIssuing`, and
  lines are checked and priced in `invoices/pricing.ts`.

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
