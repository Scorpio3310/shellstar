**Aged Receivables CSV puts due dates under `issued_on`**

Since we upgraded to 4.2, some customers' CSV exports of Aged Receivables are wrong.

Harbour Coffee's bookkeeper imports their ageing CSV every month, and asked us to put the due date before the issue date. We saved a column layout for Harbour with `invoice_number`, `customer_name`, `currency`, `due_date`, `issued_on` in that order. Their CSV now has the headings in that order, but the dates under them are swapped: the `issued_on` column holds the due dates and `due_date` holds the issue dates. INV-2026-0001, issued on 5 January and due on 19 January, came out as issued on the 19th and due on the 5th, so their import had every invoice falling due on the day it was issued. The same run as JSON, and the text version we email, show the right dates under the right headings. Exports that use no layout at all are correct.

It isn't only Harbour's. Other CSV exports that use a layout don't download at all since the upgrade: the API answers `500` with "Something went wrong on our side". That happens for Aged Receivables with our account-wide layout (which starts with `due_date`, `invoice_number`, `amount_due`), for Aged Receivables with a layout that adds the optional `po_number` column, and for Atlas Freight's payments received with their own layout. The same runs as JSON work.

What we expect:

- A report's CSV has exactly the columns of the layout that run uses (the customer's own layout for a run for one customer, else the account's layout, else the report's own columns), in that order, and under each heading that column's own values: the same columns and values as the JSON of the same run. That goes for every report, not just Aged Receivables; for layouts that reorder columns, leave some out, add optional ones, or do all three; and for every way an export is made: `GET /v1/reports/:id?format=csv`, `ledger report … --format csv`, and saved reports.
- Nothing else changes: reports without a layout and layouts that only leave columns out (which export correctly today), the JSON and text output, the totals, the semicolon and byte-order-mark options, saving, reading and removing layouts and the checks on them, the list of a report's columns, and the invoice export all stay exactly as they are.

Run the tests with `npm test`.
