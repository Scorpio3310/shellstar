# Audit: ts-ledger-export-columns

Reviewed by: independent review, 2026-12-15. Checked each test against the issue, that none reads `sources` or an internal type (so a fix in the CSV writer, as solution-alt's, passes like one in `resolveLayout`), and that the repo's CHANGELOG hints at the cause without naming it; no change.

The base is ledger with the Full layer (`ledger-full`): a reporting module of 23 reports, a column
registry, account and customer column layouts, saved reports and subscriptions, a dashboard,
CSV/text/HTML writers, routes, a CLI and docs. Rows are positional, in each report's own order of columns (`availableColumns`); a resolved layout
carries, for each column it shows, the position of that column's value in a row (`sources`). Only the
CSV writer reads `sources`; JSON, text and HTML look values up by column id.

The repo stage changes one expression in `resolveLayout` (`src/reports/columns/layout.ts`): for a saved
layout, `sources` are positions in the layout's own order (`ordered.indexOf(id)`) instead of positions in
the row (`available.indexOf(id)`). With no layout, or a layout that only leaves columns out, the two
agree, so those exports and the visible suite stay correct. Any reordering or added optional column puts
the wrong cells under the CSV's headings: a swap of `due_date` and `issued_on` swaps the dates silently;
most other layouts make a cell of the wrong kind reach `csvValue`, which throws, and the API answers 500.
The solution restores `available.indexOf(id)`. The trail the agent must follow: CSV writer → layout
`sources` → `resolveLayout`/`orderedColumns` → the positional rows of the report definitions, in a repo of
282 files and some 16,500 lines of TypeScript.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| a customer's CSV with Due moved before Issued has each date under its own heading | target | "We saved a column layout for Harbour with `invoice_number`, `customer_name`, `currency`, `due_date`, `issued_on` in that order. Their CSV now has the headings in that order, but the dates under them are swapped" and "A report's CSV has exactly the columns of the layout that run uses (the customer's own layout for a run for one customer …), in that order, and under each heading that column's own values" |
| the account's layout reorders the CSV of a run over every customer | target | "for Aged Receivables with our account-wide layout (which starts with `due_date`, `invoice_number`, `amount_due`)" and "(… else the account's layout, else the report's own columns)" |
| columns a customer reorders and leaves out are both honoured in the CSV | target | "for layouts that reorder columns, leave some out, add optional ones, or do all three" |
| an optional column a layout adds has its own values in the CSV | target | "for Aged Receivables with a layout that adds the optional `po_number` column" and "add optional ones" |
| the payments received CSV follows a customer's layout as well | target | "for Atlas Freight's payments received with their own layout" and "That goes for every report, not just Aged Receivables" |
| every report's CSV gives the same columns and values as its JSON under a layout | target | "the same columns and values as the JSON of the same run. That goes for every report, not just Aged Receivables" |
| ledger report exports a customer's CSV in the order they chose | target | "for every way an export is made: `GET /v1/reports/:id?format=csv`, `ledger report … --format csv`, and saved reports" |
| a saved CSV report uses the customer's layout | target | "for every way an export is made: … and saved reports" |
| a report without layouts exports its own columns as before | keep | "Nothing else changes: reports without a layout … stay exactly as they are" and "Exports that use no layout at all are correct." |
| a layout that only leaves columns out keeps every value under its heading | keep | "layouts that only leave columns out (which export correctly today)" |
| the JSON of a run follows the customer's layout | keep | "The same run as JSON … show[s] the right dates under the right headings" and "the JSON and text output … stay exactly as they are" |
| the text table follows the customer's layout | keep | "the text version we email, show the right dates under the right headings" and "the JSON and text output" |
| a layout can be saved, read back and removed | keep | "saving, reading and removing layouts and the checks on them" |
| a layout naming a column the report does not have is refused | keep | "saving, reading and removing layouts and the checks on them" |
| a report's columns are listed with the optional ones | keep | "the list of a report's columns" |
| a customer's layout changes only that customer's runs | keep | "the customer's own layout for a run for one customer, else the account's layout, else the report's own columns" and "reports without a layout … stay exactly as they are" |
| ageing totals per currency are unchanged | keep | "the totals" |
| semicolon CSV with a byte order mark is written as before | keep | "the semicolon and byte-order-mark options" |
| the invoice export keeps its columns | keep | "the invoice export" |

The data is made through the API in each test (three customers, five invoices, two payments, a credit
note; the clock ends on 2026-03-31), and the CLI test runs `runCli` over the same store. The tests read
only outputs: CSV (parsed per RFC 4180), JSON, text and layout bodies; none looks at `sources` or any
internal type, so a fix in the CSV writer passes as well as one in `resolveLayout`. CSV cells are compared
as text: amounts with the currency's decimals, counts as integers, empty cells as "".

## solution-alt

Written apart: leaves `resolveLayout` as it is and makes the CSV writer find each shown column's position
in the row by its id (a map from `availableColumns(table.definition)`, built once per export), ignoring
`sources`. It touches only `src/reports/output/csv-writer.ts`.

## partial-headers-only

Takes the swapped values for the truth and heads each CSV column with the column its values come from
(`availableColumns(definition)[sources[i]]`). The CSV no longer contradicts itself, but it ignores the
layout's order and still fails where kinds clash: every target test fails (target 0/8, keep 11/11).

## partial-default-columns

Fixes `sources` with `definition.columns.indexOf(id)`: right for the report's default columns, which come
first in a row, but an optional column a layout adds gets -1 and comes out empty. The swap, account and
CLI tests pass; the optional-column and CSV-equals-JSON tests fail (target 6/8, keep 11/11).
