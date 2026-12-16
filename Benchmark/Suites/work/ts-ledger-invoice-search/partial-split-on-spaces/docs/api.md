# Ledger HTTP API

Version 4.1. Every path below `/v1` needs an API key; `/health` does not.

## Conventions

**Authentication.** Send one of the configured keys as a bearer token:

```
Authorization: Bearer sk_live_…
```

A missing or unknown key is answered `401` with the code `unauthorized`.

**Bodies.** Requests and responses are JSON (`Content-Type: application/json`), except the CSV exports
and rendered invoices. A request body must be a JSON object; unknown fields are refused, so a typo is an
error rather than a silent no-op.

**Amounts.** Money is never sent or returned as a JSON number. Amounts are decimal strings in the
currency of the record they belong to, such as `"1955.30"`. Responses give amounts with exactly as many
decimals as the currency has. Quantities and unit prices may have up to six decimals and are returned as
they were sent. Payment links give the amount as a whole number of the currency's minor unit
(`amount_minor`).

**Currencies.** USD, EUR, GBP, CHF, SEK, NOK, DKK, PLN, CZK, JPY and KWD. A customer has one currency,
and every invoice, payment and credit note for that customer is in it.

**Dates and times.** Dates are `YYYY-MM-DD`; instants are ISO 8601 in UTC
(`2026-03-02T09:00:00.000Z`).

**Ids.** Every record has an id with a prefix that says what it is: `cus_`, `inv_`, `li_`, `pay_`,
`cn_`, `txr_`, `prod_`, `rec_`, `evt_`, `msg_`, `we_`, `whd_`. Ids are opaque; do not parse them.

**Errors.** Every error has the same shape:

```json
{ "error": { "code": "invalid_parameter", "message": "amount must be more than zero", "param": "amount" } }
```

| Status | Code | When |
| --- | --- | --- |
| 400 | `invalid_parameter` | A field or query parameter is missing or wrong; `param` names it. Fields inside lists are named like `lines[2].unit_price`. |
| 400 | `invalid_query` | A search query (`q`) that can't be read; `position` says where. See [Searching invoices](#searching-invoices). |
| 400 | `invalid_json` | The body is not JSON. |
| 400 | `invalid_idempotency_key` | The `Idempotency-Key` header is empty, too long or has spaces. |
| 401 | `unauthorized` | No valid API key. |
| 404 | `not_found` | No such record, or no such route. |
| 405 | `method_not_allowed` | The path exists, the method does not; `Allow` lists the methods. |
| 409 | varies | The request conflicts with the record's state: `invalid_state`, `email_taken`, `overpayment`, `has_payments`, `no_lines`, `invoice_not_payable`, `credit_exceeds_due`, `customer_archived`, `idempotency_key_reused`. |
| 415 | `unsupported_media_type` | A body that is not JSON. |
| 429 | `rate_limited` | Too many requests for this key; `Retry-After` says how many seconds to wait. |
| 500 | `internal_error` | A fault on our side. Nothing about it is in the response; it is logged. |

**Request ids.** Every response has an `X-Request-Id` header. Send your own (letters, digits, `.`, `_`,
`:`, `-`, up to 128) to have it echoed back; otherwise a new one is made.

**Idempotency.** A `POST` may carry an `Idempotency-Key` header. If a request with the same key, method,
path and body succeeded in the last 24 hours, its response is returned again, with
`Idempotent-Replayed: true`, and nothing is done twice. The same key with a different request is a
`409 idempotency_key_reused`. Failed requests are not remembered, so they can be retried with the same key.

**Rate limits.** Each API key may make `rate_limit_per_minute` requests (600 by default) in a burst, and
earns them back evenly over a minute.

### Lists and pages

Lists are returned newest first; records made at the same instant come larger id first. Lists take
`page` (from 1) and `per_page` (1 to 100, default 20):

```
GET /v1/invoices?page=2&per_page=50
```

```json
{ "data": [ … ], "page": 2, "per_page": 50, "total": 132 }
```

A `page` or `per_page` that is not a whole number in range is a `400 invalid_parameter` naming it. A page
past the end has an empty `data`.

## Customers

| | |
| --- | --- |
| `GET /v1/customers` | List. `email` finds one customer by email; `include_archived=true` includes archived customers. |
| `POST /v1/customers` | Create. |
| `GET /v1/customers/:id` | Read. |
| `PATCH /v1/customers/:id` | Change any field but `currency`. |
| `POST /v1/customers/:id/archive` | Archive: the customer gets no new invoices. Existing ones are unchanged. |
| `GET /v1/customers/:id/balance` | What the customer owes across open and uncollectible invoices. |
| `GET /v1/customers/:id/statement` | `from` and `to` required; `format=text` for a printable statement. |

Fields: `name`, `email` (unique, compared without case), `currency`, `locale` (default from the
configuration, `en-US`), `payment_terms_days` (0 to 365, default 30), `tax_exempt`, `tax_id`, and
`address` with `line1`, `line2`, `city`, `postal_code` and `country`.

The locale decides how amounts and dates look in everything the customer reads: rendered invoices,
emails, reminders and statements.

## Tax rates

`GET /v1/tax_rates` (`include_inactive=true` for all), `POST /v1/tax_rates`, `GET /v1/tax_rates/:id`,
`PATCH /v1/tax_rates/:id`. Fields: `name`, `percent` (a decimal string from 0 to 100, up to four
decimals), `country`, `active`. Tax rates are never deleted, only made inactive; inactive rates stay on
the invoices that have them but cannot be put on new lines.

## Products

`GET /v1/products` (paged; `include_inactive=true` for all), `POST /v1/products`,
`GET /v1/products/:id`, `PATCH /v1/products/:id`.

```json
{ "name": "Consulting hour", "unit_label": "hour", "prices": { "USD": "140.00", "EUR": "130.00" }, "tax_rate": "txr_…" }
```

An invoice line may name a product instead of giving a description and unit price: see below. Changing a
product's price does not change invoices that already have it.

## Invoices

| | |
| --- | --- |
| `GET /v1/invoices` | List, paged. `status` and `customer` filter; `q` searches. |
| `POST /v1/invoices` | Create a draft. |
| `GET /v1/invoices/:id` | Read. |
| `PATCH /v1/invoices/:id` | Change a draft's `memo`, `po_number` or all its `lines`. |
| `DELETE /v1/invoices/:id` | Delete a draft. |
| `POST /v1/invoices/:id/lines` | Add one line to a draft. |
| `DELETE /v1/invoices/:id/lines/:line` | Remove one line from a draft. |
| `POST /v1/invoices/:id/finalize` | Number and issue the draft. |
| `POST /v1/invoices/:id/void` | Cancel an open invoice that has no payments. |
| `POST /v1/invoices/:id/mark_uncollectible` | Write off an open invoice. It still takes payments. |
| `POST /v1/invoices/:id/duplicate` | A new draft with the same customer, lines and memo. |
| `POST /v1/invoices/:id/payment_link` | A signed link to the payment provider's checkout for the amount due. |
| `POST /v1/invoices/:id/send` | Email the invoice to the customer (through the outbox). |
| `GET /v1/invoices/:id/render` | The invoice as the customer sees it: `format=text` (default) or `html`. |
| `GET /v1/invoices/:id/instalments` | Split what is due: `count` (1 to 24, default 3), `interval_days` (default 30). |
| `GET /v1/outbox/:id` | An email that was composed: `to`, `subject`, `text`, `html`. |

### Searching invoices

`GET /v1/invoices?q=…` lists the invoices that match a query, and `ledger invoices list --query …` prints
them. A query is a list of terms separated by spaces, and an invoice must match every term:

```
GET /v1/invoices?q=customer:harbour is:overdue total:>=1000 -po:"NW 12:30"
```

| Term | Matches invoices … |
| --- | --- |
| `status:S` | whose status is S |
| `is:overdue` | that are open and were due before today |
| `is:unpaid` | that are open or uncollectible |
| `is:partly_paid` | that are open or uncollectible, have had a payment, and still have something due |
| `customer:TEXT` | whose customer's name contains TEXT |
| `number:TEXT`, `po:TEXT` | whose number, or PO number, contains TEXT; drafts have no number |
| `currency:C` | in currency C (upper or lower case) |
| `total:N`, `total:>N`, `total:>=N`, `total:<N`, `total:<=N` | by total |
| `issued:D`, `issued:D1..D2`, `issued:D1..`, `issued:..D2` | issued on D, or in the range, both ends included; drafts never match |
| `due:…` | the same, by due date |
| a word or `"a phrase"` | whose number, customer's name or PO number contains it |

Text is matched ignoring case. Today is the service clock's date, in UTC. `N` is a plain decimal number
compared exactly with the invoice's total in the invoice's own currency, never rounded to it: `total:1000`
matches $1,000.00, ¥1,000 and KWD 1,000.000, and `total:12.345` matches no USD invoice. A `-` before a
term matches the invoices the term does not.

A value or a phrase may be quoted to hold spaces, colons or quotes; inside quotes `\"` is a quote and `\\`
a backslash. An unquoted word with a colon is always `field:value`, so quote text that has a colon in it.

A query that can't be read is answered `400`, with the position of the problem, counted in characters of
the query from 0. The first problem from the left is reported.

```json
{ "error": { "code": "invalid_query", "message": "unknown field: colour (at position 12)", "param": "q", "position": 12 } }
```

`q` works together with `status`, `customer`, `page` and `per_page`: the pages go through the invoices
that match all of them, and `total` counts them. An empty `q` is no query.

### Creating

```json
{
  "customer": "cus_…",
  "lines": [
    { "description": "Data pipeline review (hours)", "quantity": "12.5", "unit_price": "140.00", "tax_rate": "txr_…" },
    { "product": "prod_…", "quantity": "1" }
  ],
  "memo": "Thank you for your business.",
  "po_number": "NW-4410"
}
```

A line has a `description`, a `quantity` (more than zero), a `unit_price` (zero or more) and an optional
`tax_rate`, or a `product` and a `quantity`; a line with a product may still give any of the others to
override the product's. The invoice takes the customer's currency.

### Amounts

Each line's `amount` is its quantity times its unit price, rounded half up (away from zero) to the
currency's smallest unit. Each line's `tax` is its amount times its tax rate, rounded the same way. The
invoice's `subtotal` and `tax` are the sums of its lines', and `total` is their sum. Lines are rounded one
by one and then added; the invoice is never rounded as a whole. A tax-exempt customer's lines have no tax.

`amount_credited` and `amount_paid` are the sums of the invoice's credit notes and payments;
`amount_due` is what is left. A void invoice has nothing due.

### States

```
draft ──finalize──▶ open ──payments, credit notes──▶ paid
                     │  └──mark_uncollectible──▶ uncollectible ──payments──▶ paid
                     └──void──▶ void
```

Only drafts change. Finalizing gives the invoice the next number of its year (`INV-2026-0001`, …), the
issue date (today), and the due date (today plus the customer's payment terms). An invoice whose total is
zero is paid as soon as it is finalized.

### The invoice object

```json
{
  "id": "inv_…",
  "object": "invoice",
  "number": "INV-2026-0001",
  "status": "open",
  "customer": "cus_…",
  "currency": "USD",
  "lines": [
    { "id": "li_…", "description": "Data pipeline review (hours)", "quantity": "12.5", "unit_price": "140.00",
      "tax_rate": "txr_…", "product": null, "amount": "1750.00", "tax": "155.31" }
  ],
  "subtotal": "1799.99",
  "tax": "155.31",
  "total": "1955.30",
  "amount_credited": "0.00",
  "amount_paid": "0.00",
  "amount_due": "1955.30",
  "memo": null,
  "po_number": "NW-4410",
  "created_at": "2026-03-02T09:00:00.000Z",
  "issued_on": "2026-03-02",
  "due_on": "2026-04-01",
  "paid_at": null,
  "voided_at": null,
  "marked_uncollectible_at": null
}
```

### Payment links

`POST /v1/invoices/:id/payment_link` answers:

```json
{
  "object": "payment_link",
  "url": "https://pay.example/checkout?invoice=INV-2026-0001&amount=195530&currency=USD&sig=…",
  "invoice": "INV-2026-0001",
  "amount_minor": 195530,
  "currency": "USD"
}
```

`amount` and `amount_minor` are the amount due in the currency's minor unit (cents for USD). `sig` is an
HMAC-SHA256 of the other parameters with the configured payment secret. Only open and uncollectible
invoices with something due have links.

## Payments

`GET /v1/payments` (paged; `invoice`, `from` and `to` filter on the date received), `POST /v1/payments`,
`GET /v1/payments/:id`.

```json
{ "invoice": "inv_…", "amount": "200.00", "method": "bank_transfer", "reference": "BACS 0042", "received_on": "2026-03-02" }
```

`amount` is a decimal string with no more decimals than the currency has. `currency` may be given and
must then be the invoice's. `method` is `bank_transfer`, `card`, `cash`, `cheque` or `other`.
`received_on` defaults to today and cannot be in the future. A payment of more than is due is a
`409 overpayment`. An invoice paid in full becomes `paid`.

## Credit notes

`GET /v1/credit_notes` (`invoice` filters), `POST /v1/credit_notes`, `GET /v1/credit_notes/:id`. A credit
note lowers what is due on an open or uncollectible invoice, by at most what is due:

```json
{ "invoice": "inv_…", "amount": "25.00", "reason": "Delivered late" }
```

Credit notes are numbered `CN-2026-0001`, … An invoice credited in full becomes `paid`.

## Reminders

`GET /v1/reminders?as_of=2026-04-20` lists the overdue invoices that still have something due, longest
overdue first, with the text of the reminder each should get: `gentle` from 1 day overdue, `firm` from 14,
`final` from 30. `POST /v1/reminders/send` puts those reminders in the outbox, at most one per invoice and
level, and records an `invoice.reminded` event for each.

## Recurring invoices

`GET /v1/recurring`, `POST /v1/recurring`, `GET /v1/recurring/:id`, `POST /v1/recurring/:id/pause`,
`POST /v1/recurring/:id/resume`, `POST /v1/recurring/run?as_of=…`.

A schedule has a `customer`, `lines` (as on invoices), an `interval` (`monthly`, `quarterly`, `yearly`),
a `start_on`, an optional `end_on`, and `auto_finalize`. A run makes one draft (or, with `auto_finalize`,
one open invoice) for every period that has started since the last run. Periods keep to the start day of
the month, or the month's last day when it is shorter.

## Exports

`GET /v1/exports/invoices.csv` and `GET /v1/exports/payments.csv`, with optional `from` and `to` (issue
date for invoices, date received for payments). CSV is RFC 4180 with CRLF line ends. Amounts are plain
decimals with the currency's number of decimals, without currency symbols or thousands separators. Text
that a spreadsheet would read as a formula is prefixed with `'`.

Invoice columns: `number, status, customer_id, customer_name, currency, issued_on, due_on, subtotal, tax,
total, amount_credited, amount_paid, amount_due, po_number`. Drafts are left out.

Payment columns: `payment_id, received_on, invoice_number, customer_name, currency, amount, method,
reference`.

## Reports

Aged receivables, open invoices, customer balances and activity, a cash forecast, invoices by state,
sales by customer and by product, top customers, the tax summary, revenue, collections and DSO by month,
recurring revenue, payments, days to pay, credit notes and their reasons, write-offs, the invoice register
and the price list: every report is a table that can be had as JSON, CSV, text or HTML, with
columns that can be reordered, hidden or added to for the account or per customer. The whole of it is in
[reports.md](reports.md); in short:

| | |
| --- | --- |
| `GET /v1/reports` | The reports there are, with their parameters and columns. |
| `GET /v1/reports/:id` | Run one. `as_of`, or `from` and `to`, `customer`, `currency` as the report takes them; `format` is `json`, `csv`, `text` or `html`; for CSV, `delimiter` (`comma`, `semicolon`, `tab`) and `bom`. |
| `GET /v1/reports/:id/columns` | Every column the report can show, default and optional. |
| `GET /v1/reports/:id/layouts` | The layouts saved for the report. |
| `GET /v1/reports/:id/layouts/:scope` | The layout of `default` (the account) or of a customer: what was saved, and the columns a run shows. |
| `PUT /v1/reports/:id/layouts/:scope` | Save a layout: `columns` (shown first, in order) and `hidden`. |
| `DELETE /v1/reports/:id/layouts/:scope` | Remove it; the report falls back to the account's layout, then its own columns. |
| `GET/POST /v1/saved_reports`, `GET/PATCH/DELETE /v1/saved_reports/:id` | Reports kept with their parameters under a name. |
| `GET /v1/saved_reports/:id/run` | Run a saved report; `format` overrides its own. |
| `GET/POST /v1/report_subscriptions`, `GET/PATCH/DELETE /v1/report_subscriptions/:id` | Saved reports sent to people daily, weekly or monthly. |
| `POST /v1/report_subscriptions/deliver` | Make the deliveries that are due, as `ledger report deliver` does. |
| `GET /v1/report_deliveries`, `GET /v1/report_deliveries/:id` | What subscriptions made, for a mail worker to send. |
| `GET /v1/dashboard` | Each currency's balances, DSO, invoicing, collections and top customers; `as_of`, `currency`. |

A report never changes anything, and a parameter it does not take is refused rather than ignored.

## Events and webhooks

`GET /v1/events` lists what happened, newest first and paged; `type` and `subject` (a record's id)
filter. Event types: `customer.created`, `customer.updated`, `customer.archived`, `tax_rate.created`,
`invoice.created`, `invoice.finalized`, `invoice.paid`, `invoice.voided`, `invoice.marked_uncollectible`,
`invoice.sent`, `invoice.reminded`, `payment.recorded`, `credit_note.issued`, `recurring.invoiced`.

Webhook endpoints receive events as they happen:

| | |
| --- | --- |
| `GET /v1/webhook_endpoints` | List. |
| `POST /v1/webhook_endpoints` | Create: `url` (https; http only on localhost), `description`, `events` (empty for all). The response has the `secret`, shown only here. |
| `PATCH /v1/webhook_endpoints/:id` | Change `url`, `description`, `events` or `active`. |
| `DELETE /v1/webhook_endpoints/:id` | Delete; pending deliveries are dropped. |
| `POST /v1/webhook_endpoints/:id/roll_secret` | A new secret; the old one stops working at once. |
| `GET /v1/webhook_endpoints/:id/deliveries` | The endpoint's deliveries, paged; `status` filters. |
| `GET /v1/webhook_deliveries/:id` | One delivery. |
| `POST /v1/webhook_deliveries/:id/redeliver` | Send again at the next run. |

Deliveries are sent by `ledger webhooks deliver` (run it every minute). Each is a `POST` of the event as
JSON with the headers `Ledger-Event-Type`, `Ledger-Delivery` and `Ledger-Signature: t=<unix time>,v1=<hex>`,
where `v1` is an HMAC-SHA256 of `<t>.<body>` with the endpoint's secret. Refuse deliveries whose `t` is
more than five minutes from your clock. Any 2xx answer is success; anything else is retried after 1 and
5 minutes, then 30 minutes, 2, 6, 12 and 24 hours, then given up.

## Health

`GET /health` answers `{"status": "ok", "version": "4.2.1"}` without a key.
