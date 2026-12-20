# Reports

Reports read the ledger and never change it. Each one is a table: a fixed set of columns, rows made from
invoices, payments, credit notes, products or recurring schedules, and totals per currency. Any report can
be had as JSON, CSV, a text table or an HTML fragment, over the API or on the command line, and every
report's columns can be reordered, hidden or added to: for the whole account, or for one customer.

- [Running a report](#running-a-report)
- [Columns and layouts](#columns-and-layouts)
- [Formats](#formats)
- [Saved reports](#saved-reports)
- [Subscriptions](#subscriptions)
- [The dashboard](#the-dashboard)
- [On the command line](#on-the-command-line)
- [How reports are made](#how-reports-are-made)
- [The reports and their columns](#the-reports-and-their-columns)

## Running a report

```
GET /v1/reports                          the reports there are
GET /v1/reports/:id                      run one
GET /v1/reports/:id/columns              every column it can show
```

A report takes some of these parameters, and refuses the others with `400 invalid_parameter`, so that a
filter it would ignore is never mistaken for one it applied:

| Parameter | Meaning |
| --- | --- |
| `as_of` | The day amounts are aged to and balances taken on, `YYYY-MM-DD`. Today when not given. What is owed is what was owed at the end of that day: payments and credit notes after it do not count, and an invoice or credit note voided after it, or an invoice written off after it, still does. |
| `from`, `to` | The period of a report over a period, both days included. Without them, the year so far: 1 January to `as_of`. At most ten years. |
| `customer` | Only this customer's records. A run for one customer uses that customer's layout, if they have one. |
| `currency` | Only records in this currency. Amounts of different currencies are never added together. |
| `format` | `json` (the default), `csv`, `text` or `html`. |
| `delimiter`, `bom` | For CSV only: `comma` (the default), `semicolon` or `tab`, and `bom=true` to start the file with a byte order mark. |

```
GET /v1/reports/aged-receivables?as_of=2026-03-31&customer=cus_4k2m9x&format=csv
```

## Columns and layouts

Every column has an id (`due_date`), a header for people (`Due`) and a kind: `text`, `date`, `month`,
`amount`, `count`, `decimal` or `percent`. Columns several reports share, such as `customer_name` or
`amount_due`, are the same column everywhere. A report has **default** columns, which it shows when
nothing says otherwise, and **optional** ones, which a layout can add.

A **layout** says which columns a report shows, and in what order:

```json
{"columns": ["due_date", "issued_on", "invoice_number", "po_number"], "hidden": ["customer_name"]}
```

- `columns` come first, in the order given. They may include optional columns, which shows them.
- The report's other default columns follow, in the report's order. A column added to a report in a later
  release therefore turns up at the end of an existing layout rather than disappearing.
- `hidden` columns are left out, default or not.
- Every column named must be one of the report's; none may be both in `columns` and in `hidden`; and the
  layout must leave something to show.

Layouts are kept per report, for a **scope**: `default`, the account's layout, or a customer's id.

```
GET    /v1/reports/:id/layouts           every layout saved for the report
GET    /v1/reports/:id/layouts/:scope    the scope's saved layout, and the columns a run would show
PUT    /v1/reports/:id/layouts/:scope    save one, replacing what was there
DELETE /v1/reports/:id/layouts/:scope    remove it
```

A run of a report for one customer (`customer=…`) uses the customer's layout; without one, or for a run
over every customer, the account's; without that, the report's own columns. The JSON of a run says which
it used, in `layout`: `customer`, `account` or `report`.

A layout is how a report looks whatever it is written as. JSON, CSV, text and HTML show the same columns
in the same order, each with its own values; a customer whose bookkeeper imports their CSV every month
can move `due_date` before `issued_on` and get exactly that.

## Formats

**JSON.** `columns` lists the shown columns with their headers and kinds; each row is an object keyed by
column id, in the layout's order; `totals` has a line per currency with the sums of the report's total
columns. Amounts are decimal strings with the currency's decimals, counts are numbers, empty cells `null`.

```json
{
  "object": "report",
  "report": "customer-balances",
  "as_of": "2026-03-31",
  "layout": "report",
  "columns": [{"id": "customer_id", "header": "Customer ID", "kind": "text"}, …],
  "rows": [{"customer_id": "cus_4k2m9x", "customer_name": "Harbour Coffee", "currency": "GBP", "open_invoices": 3, "amount_due": "580.00", …}],
  "totals": [{"currency": "GBP", "rows": 2, "values": {"amount_due": "980.00", …}}],
  "generated_at": "2026-03-31T09:00:00.000Z"
}
```

**CSV.** A heading row of column ids, then a line per row, in the layout's columns and order; RFC 4180,
CRLF, with text that a spreadsheet would run as a formula defused as in the other exports. There is no
totals line: the sheet sums its own columns, and a totals line breaks imports. The response offers the file
as `<report>[-<customer>]-<date or period>.csv`. For Excel where the comma is the decimal mark, ask for
`delimiter=semicolon&bom=true`.

**Text.** The title, what the report covers, the column headers, the rows, and a totals line per
currency; numbers line up on the right. For terminals and emails.

**HTML.** A `<section class="report">` with a heading and a `<table>`: headers in `<thead>`, rows in
`<tbody>`, totals in `<tfoot>`, numeric cells with `class="num"`. No styles of its own.

## Saved reports

A saved report is a report with its parameters and format, kept under a name ("Harbour's ageing", "Last
month's sales"). Running it runs the report as it is then, with the layout in force then.

```
GET    /v1/saved_reports                 newest first; ?report= to filter
POST   /v1/saved_reports                 {"name", "report", "period"?, "from"?, "to"?, "as_of"?, "customer"?, "currency"?, "format"?}
GET    /v1/saved_reports/:id
PATCH  /v1/saved_reports/:id             any field but report
DELETE /v1/saved_reports/:id
GET    /v1/saved_reports/:id/run         ?format= to override its format
```

Instead of fixed dates, a saved report over a period can name a `period` relative to the day it runs:
`this_month`, `last_month`, `this_quarter`, `last_quarter`, `this_year` or `last_year`. "This" periods end
on the day it runs; "last" ones are whole. Names are unique, whatever their case.

## Subscriptions

A subscription sends a saved report to up to ten people on a schedule: `daily`, `weekly` on a `weekday`
(1 for Monday to 7 for Sunday) or `monthly` on a `month_day` (1 to 28), as `csv` (the default), `text`,
`html` or `json`.

```
GET    /v1/report_subscriptions            newest first; ?saved_report= to filter
POST   /v1/report_subscriptions            {"saved_report", "recipients", "frequency", "weekday"?, "month_day"?, "format"?, "active"?}
GET    /v1/report_subscriptions/:id
PATCH  /v1/report_subscriptions/:id        any field but saved_report
DELETE /v1/report_subscriptions/:id
POST   /v1/report_subscriptions/deliver    make the deliveries that are due now
GET    /v1/report_deliveries               newest first, without their bodies; ?subscription= to filter
GET    /v1/report_deliveries/:id           one, with the report in `body`
```

Ledger does not send email itself. `ledger report deliver`, run from cron (or `POST
/v1/report_subscriptions/deliver`), runs every active subscription whose `next_run_on` has come and makes
a **delivery** per recipient: the subject (`<saved report's name>: <report's title>, <what it covers>`),
the rendered report, its content type and, for CSV, the file name. A mail worker reads
`GET /v1/report_deliveries` and sends them, as it does the outbox. The report is run as it is on the day
of the delivery, with the layout in force then.

A subscription that was due several times while nothing ran is delivered once, and its next run is the
next one after today. Changing its schedule, or turning it back on with `"active": true`, counts from
today too. A subscription whose saved report has been deleted is turned off at its next run.

## The dashboard

`GET /v1/dashboard` gives, for each currency, what is owed and overdue, the number of open invoices, DSO
this month, what was invoiced this month and last, what was collected this month, and the five customers
invoiced the most this year. `as_of` moves the day it is taken on, `currency` keeps one currency. Every
figure comes from one of the reports above (customer balances, DSO by month, sales by customer,
collections by month, top customers), so the dashboard and the reports always agree.

```json
{"object": "dashboard", "as_of": "2026-03-31", "currencies": [{"currency": "GBP", "receivables": "980.00", "overdue": "980.00", "open_invoices": 4, "dso": "72.4", "invoiced_this_month": "240.00", "invoiced_last_month": "618.00", "collected_this_month": "80.00", "top_customers": [{"customer": "cus_4k2m9x", "name": "Harbour Coffee", "total": "630.00"}, …]}]}
```

## On the command line

```
ledger report list
ledger report columns aged-receivables
ledger report layout aged-receivables --customer cus_4k2m9x --columns due_date,issued_on --hidden customer_name
ledger report layout aged-receivables --customer cus_4k2m9x --reset
ledger report aged-receivables --as-of 2026-03-31 --customer cus_4k2m9x --format csv --out ageing.csv
ledger report sales-by-customer --from 2026-01-01 --to 2026-03-31
ledger report saved
ledger report saved srp_8w2k1q --out sales.csv
ledger report deliver
```

The command line runs the same reports with the same layouts as the API. The default format there is
`text`.

## How reports are made

```
routes/reports.ts, cli/report.ts
        │
        ▼
reports/service.ts ── params.ts (check the parameters)
        │           ── definitions/<report>.ts ─▶ rows   (through source.ts, which only reads)
        │           ── preferences/service.ts ─▶ the layout for the run
        │           ── columns/layout.ts ─▶ the columns to show, from the registry
        ▼
reports/table.ts (rows, layout, totals) ─▶ output/csv-writer.ts, output/text-writer.ts,
                                           output/html-writer.ts, serializers/report.ts
```

- A **definition** (`reports/definitions/`) names the report's default and optional columns, the
  parameters it takes and the columns it totals, and makes its rows. A row is positional: one cell for
  each column the report has, default columns first and then optional ones (`availableColumns`), whatever
  the layout. Definitions build rows with `makeRow`, from values keyed by column id.
- The **column registry** (`reports/columns/registry.ts`) holds every column by id: the shared ones in
  `columns/common.ts`, and each report's own. It is built when the app starts, and refuses a report that
  names a column nobody registered.
- **Preferences** (`preferences/`) are the saved layouts; `PreferenceService.forRun` chooses the one a
  run uses.
- **`resolveLayout`** (`reports/columns/layout.ts`) turns the report and the chosen preference into a
  `ReportLayout`: the columns to show, in order, and for each the position of its value in a row
  (`sources`).
- The **writers** take the table. The JSON, text and HTML writers look values up by column id; the CSV
  writer, which may write tens of thousands of rows, takes them by position through `sources`.
- Cells are written by kind in one place, `columns/cells.ts`, so a date or an amount reads the same in
  every format.

### Adding a report

1. Write `src/reports/definitions/<id>.ts`: the definition, with its own columns in `ownColumns` and
   shared ones imported from `columns/common.ts`.
2. List it in `definitions/index.ts`.
3. Test its rows over `test/reports/fixtures.ts`, and add it to this document. `test/docs/reports-doc.test.ts`
   checks that every report and column is here.

## The reports and their columns

### aged-receivables

Invoices still owed on a date, by how long they have been overdue. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `invoice_number` | Invoice | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `issued_on` | Issued | date | default |
| `due_date` | Due | date | default |
| `days_overdue` | Days overdue | count | default |
| `current` | Current | amount, totalled | default |
| `days_1_30` | 1-30 days | amount, totalled | default |
| `days_31_60` | 31-60 days | amount, totalled | default |
| `days_61_90` | 61-90 days | amount, totalled | default |
| `days_over_90` | Over 90 days | amount, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `po_number` | PO number | text | optional |
| `status` | Status | text | optional |
| `bucket` | Bucket | text | optional |

### aged-receivables-summary

What each customer owes on a date, by how long it has been overdue. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `current` | Current | amount, totalled | default |
| `days_1_30` | 1-30 days | amount, totalled | default |
| `days_31_60` | 31-60 days | amount, totalled | default |
| `days_61_90` | 61-90 days | amount, totalled | default |
| `days_over_90` | Over 90 days | amount, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `oldest_due_date` | Oldest due | date | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `payment_terms_days` | Terms (days) | count | optional |

### open-invoices

Issued invoices not yet paid in full, with what was charged, paid and credited. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `invoice_number` | Invoice | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `issued_on` | Issued | date | default |
| `due_date` | Due | date | default |
| `total` | Total | amount, totalled | default |
| `amount_paid` | Paid | amount, totalled | default |
| `amount_credited` | Credited | amount, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `po_number` | PO number | text | optional |
| `status` | Status | text | optional |
| `days_until_due` | Days to due | count | optional |

### customer-balances

What each customer owes on a date, and how much of it is overdue. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_id` | Customer ID | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `open_invoices` | Open invoices | count, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `overdue` | Overdue | amount, totalled | default |
| `last_payment_on` | Last payment | date | default |
| `customer_email` | Email | text | optional |
| `payment_terms_days` | Terms (days) | count | optional |

### customer-activity

Each customer's invoices and payments from the first to a date. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `first_invoice_on` | First invoice | date | default |
| `last_invoice_on` | Last invoice | date | default |
| `invoices` | Invoices | count, totalled | default |
| `lifetime_invoiced` | Invoiced | amount, totalled | default |
| `amount_paid` | Paid | amount, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `last_payment_on` | Last payment | date | optional |
| `days_since_last_invoice` | Days since | count | optional |

### cash-forecast

What customers owe, by the week it falls due, for the next 13 weeks. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `currency` | Currency | text | default |
| `week` | Week | text | default |
| `week_starting` | From | date | default |
| `invoices` | Invoices | count, totalled | default |
| `expected` | Expected | amount, totalled | default |
| `running_total` | Running total | amount | default |
| `week_ending` | To | date | optional |

### invoice-states

How many invoices were open, overdue, paid, written off or void on a date, and for how much. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `state` | State | text | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `total` | Total | amount, totalled | default |
| `amount_paid` | Paid | amount, totalled | default |
| `amount_due` | Due amount | amount, totalled | default |
| `amount_credited` | Credited | amount, totalled | optional |

### uncollectible

Invoices written off as uncollectible and still owed. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `invoice_number` | Invoice | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `issued_on` | Issued | date | default |
| `marked_uncollectible_on` | Written off | date | default |
| `amount_due` | Due amount | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `due_date` | Due | date | optional |
| `total` | Total | amount, totalled | optional |
| `days_overdue_when_marked` | Days overdue then | count | optional |

### invoice-register

Every invoice issued over a period, void ones included, in number order. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `invoice_number` | Invoice | text | default |
| `issued_on` | Issued | date | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `status` | Status | text | default |
| `subtotal` | Subtotal | amount, totalled | default |
| `tax` | Tax | amount, totalled | default |
| `total` | Total | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `po_number` | PO number | text | optional |
| `due_date` | Due | date | optional |
| `amount_paid` | Paid | amount, totalled | optional |
| `amount_credited` | Credited | amount, totalled | optional |
| `amount_due` | Due amount | amount, totalled | optional |
| `memo` | Memo | text | optional |

### sales-by-customer

What was invoiced over a period, per customer. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `subtotal` | Subtotal | amount, totalled | default |
| `tax` | Tax | amount, totalled | default |
| `total` | Total | amount, totalled | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `average_invoice` | Average invoice | amount | optional |

### sales-by-product

What was sold over a period, per product. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `product_name` | Product | text | default |
| `currency` | Currency | text | default |
| `lines` | Lines | count, totalled | default |
| `quantity` | Quantity | decimal | default |
| `net` | Net | amount, totalled | default |
| `product_id` | Product ID | text | optional |
| `unit_label` | Unit | text | optional |
| `tax` | Tax | amount, totalled | optional |

### top-customers

Customers ranked by what was invoiced to them over a period. Takes: `period`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `rank` | Rank | count | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `total` | Total | amount, totalled | default |
| `share` | Share | percent | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `amount_paid` | Paid | amount, totalled | optional |

### tax-summary

Taxable amounts and tax over a period, per tax rate. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `tax_rate_name` | Tax rate | text | default |
| `percent` | Rate | percent | default |
| `currency` | Currency | text | default |
| `taxable` | Taxable | amount, totalled | default |
| `tax` | Tax | amount, totalled | default |
| `tax_rate_id` | Tax rate ID | text | optional |
| `country` | Country | text | optional |
| `invoices` | Invoices | count | optional |

### revenue-by-month

What was invoiced each month, and how much of it has been paid. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `month` | Month | month | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `subtotal` | Subtotal | amount, totalled | default |
| `tax` | Tax | amount, totalled | default |
| `total` | Total | amount, totalled | default |
| `amount_paid` | Paid | amount, totalled | default |

### collections-by-month

What was invoiced, collected and credited each month. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `month` | Month | month | default |
| `currency` | Currency | text | default |
| `invoiced` | Invoiced | amount, totalled | default |
| `collected` | Collected | amount, totalled | default |
| `credited` | Credited | amount, totalled | default |
| `net_change` | Net change | amount, totalled | default |

### dso-by-month

How many days of sales were still owed at the end of each month. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `month` | Month | month | default |
| `currency` | Currency | text | default |
| `receivables` | Receivables | amount | default |
| `sales_90_days` | Sales, 90 days | amount | default |
| `dso` | DSO | decimal | default |

### recurring-revenue

What active recurring schedules bill, per invoice and per month. Takes: `as_of`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_name` | Customer | text | default |
| `interval` | Every | text | default |
| `currency` | Currency | text | default |
| `per_invoice` | Per invoice | amount | default |
| `monthly` | Monthly | amount, totalled | default |
| `next_run_on` | Next invoice | date | default |
| `schedule_id` | Schedule | text | optional |
| `customer_id` | Customer ID | text | optional |
| `end_on` | Ends | date | optional |

### payments-received

Every payment received over a period. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `received_on` | Received | date | default |
| `payment_id` | Payment | text | default |
| `invoice_number` | Invoice | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `amount` | Amount | amount, totalled | default |
| `method` | Method | text | default |
| `reference` | Reference | text | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |

### payments-by-method

Payments received over a period, by payment method. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `payment_method` | Method | text | default |
| `currency` | Currency | text | default |
| `payments` | Payments | count, totalled | default |
| `received` | Received | amount, totalled | default |
| `average_payment` | Average payment | amount | optional |
| `largest_payment` | Largest payment | amount | optional |

### days-to-pay

How long customers took to pay the invoices they settled over a period. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `invoices` | Invoices | count, totalled | default |
| `average_days_to_pay` | Days to pay | decimal | default |
| `average_days_late` | Days late | decimal | default |
| `paid_late` | Paid late | count, totalled | default |
| `longest_days_to_pay` | Longest | count | default |
| `customer_id` | Customer ID | text | optional |
| `customer_email` | Email | text | optional |
| `payment_terms_days` | Terms (days) | count | optional |

### credit-notes

Credit notes issued over a period; void ones are left out. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `credit_note_number` | Credit note | text | default |
| `credited_on` | Credited | date | default |
| `invoice_number` | Invoice | text | default |
| `customer_name` | Customer | text | default |
| `currency` | Currency | text | default |
| `credit_amount` | Amount | amount, totalled | default |
| `reason` | Reason | text | default |
| `customer_id` | Customer ID | text | optional |
| `issued_on` | Issued | date | optional |

### credits-by-reason

Credit notes issued over a period, grouped by their reason. Takes: `period`, `customer`, `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `reason` | Reason | text | default |
| `currency` | Currency | text | default |
| `credit_notes` | Credit notes | count, totalled | default |
| `credit_amount` | Amount | amount, totalled | default |
| `share_of_credits` | Share | percent | optional |

### price-list

Products on sale and their prices, per currency. Takes: `currency`.

| Column | Header | Kind | Shown |
| --- | --- | --- | --- |
| `product_name` | Product | text | default |
| `currency` | Currency | text | default |
| `unit_price` | Unit price | decimal | default |
| `unit_label` | Unit | text | default |
| `tax_rate_name` | Tax rate | text | default |
| `product_id` | Product ID | text | optional |
| `description` | Description | text | optional |
