# Architecture

Ledger is one Node process with no dependencies. The HTTP API and the command line are two front ends
over the same services, which work on a store.

```
src/main.ts ─▶ cli/run.ts ─┬─▶ cli/serve.ts ─▶ http/server.ts ─▶ app.ts ─▶ routes/* ─┐
                           └─▶ cli/<command>.ts ─────────────────────────────────────┤
                                                                                      ▼
                                                     services.ts ─▶ <domain>/service.ts
                                                                         │
                                                         money/, invoices/totals.ts, render/
                                                                         │
                                                                         ▼
                                                     store/ (memory, or one JSON file)
```

## Layers

**Domain** (`customers/`, `invoices/`, `payments/`, `credit-notes/`, `tax/`, `products/`, `recurring/`,
`reminders/`, `statements/`, `webhooks/`). Each folder has the record's type, the parsing of request
bodies into inputs (`validation.ts` or `parse…` functions), and a service class that does the work and
throws domain errors (`util/errors.ts`). Services know nothing of HTTP.

**Money** (`money/`). Amounts are `Money`: a whole number of the currency's minor unit and a currency
code. Decimal text from clients is parsed into `Decimal` (a `bigint` and a scale) so that quantities and
unit prices multiply exactly; a line is rounded to the currency's minor unit once, and totals are sums of
those integers. `format.ts` turns amounts into text for people, in a locale; `toDecimalString` turns them
into text for machines (the API, CSV). Nothing in Ledger does arithmetic on JavaScript floating-point
numbers.
How each amount is rounded is set out in [rounding.md](rounding.md).

**Totals** (`invoices/totals.ts`). Invoices store lines, not amounts. `computeTotals` works out every
amount of an invoice from its lines, its tax rates, its customer's tax exemption, and its payments and
credit notes. Everything that shows an amount (the API, rendering, emails, payment links, exports,
reminders, statements) goes through it, so they cannot disagree.

**Rendering** (`render/`). `view.ts` turns an invoice's details into an `InvoiceView` of display
strings in the customer's locale; `invoice-text.ts`, `invoice-html.ts` and `email.ts` lay a view out.
Rendering does no arithmetic.

**HTTP** (`http/`, `routes/`, `serializers/`, `app.ts`). `createApp(deps).handle(request)` is a pure
function from a request to a response, so the tests call it directly and `serve` wraps it in
`node:http`. The router matches paths with `:params`; routes parse the query, call a service, and
serialize. `http/errors.ts` maps domain errors to statuses and the error body. The app authenticates,
rate-limits, replays idempotent requests, and saves the store after every successful request that is not
a `GET`.

**Store** (`store/`). A `Store` is a set of collections of plain JSON records plus named sequences.
`MemoryStore` keeps them in maps and hands out copies; `JsonFileStore` is a `MemoryStore` that reads one
file at start and writes it whole, atomically, on save. Older files are brought up to date by
`migrations.ts` as they are read. Repositories (`*-repo.ts`) hold the queries that several services
share, such as the invoice filters and the order lists are returned in.

**Reports** (`reports/`, `preferences/`). Since 4.2 a report is a definition (its columns and how its
rows are made) and everything else is shared: `reports/service.ts` checks the parameters, makes the rows
through a read-only `ReportSource`, picks the column layout the account or the customer saved
(`preferences/`), resolves it against the column registry (`reports/columns/`), and hands the table to a
writer in `reports/output/` or to `serializers/report.ts`. Rows are positional, in the report's own order
of columns; a layout carries, for each column it shows, where that column's value is in a row. See
[reports.md](reports.md#how-reports-are-made).

**Dependencies** (`deps.ts`). Every service gets `{ store, clock, ids, config }`. The tests pass a memory
store, a clock they move by hand, and ids counted from 1, so that every run is the same.

## Requests, step by step

`POST /v1/payments`, for example:

1. `app.ts` lower-cases the headers, authenticates the key and takes a token from its rate bucket.
2. The router finds `routes/payments.ts`; an `Idempotency-Key` that was seen before returns the kept
   response here.
3. The route reads the JSON body; `parseNewPayment` checks its fields and gives a `NewPayment`.
4. `PaymentService.record` loads the invoice's details, checks its state and currency, parses the amount
   in the invoice's currency, refuses overpayment, inserts the payment, marks the invoice paid if
   nothing is left, and records events (which queue webhook deliveries).
5. The route serializes the payment; the app keeps the response for the idempotency key, saves the
   store, and adds `X-Request-Id`.

## Where new things go

- A new report: a definition in `src/reports/definitions/`, listed in `definitions/index.ts`, with its
  columns in the column registry (shared ones in `reports/columns/common.ts`). It gets the API, the CLI,
  every format and layouts with no more code. Reports read; they never change the store. See
  [reports.md](reports.md#adding-a-report).
- A new record type: its type, a collection in `store/store.ts` and `memory-store.ts`, a migration if
  old files need it, a service, a serializer, routes.
- A new setting: `config.ts` (file key, environment variable, default) and a line in `README.md`.

## Tests

`test/` mirrors `src/`. Unit tests call functions directly; API tests go through
`createApp().handle` with the helpers in `test/helpers.ts` (`makeApp`, `get`, `post`, `createCustomer`,
`issueInvoice`, …). Nothing touches the network, and files are only written under the OS temp folder.
