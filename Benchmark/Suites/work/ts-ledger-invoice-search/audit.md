# Audit: ts-ledger-invoice-search

Reviewed by: independent review, 2026-12-16. Checked every position and match against the ticket, and ran three more half fixes: the instruction now says a term's value is all of it after the colon, an operator included (`total:>=abc` was refused at its `>`, which a reader could have put at the number), and that any query the API refuses is a usage error on the command line; the overdue test gains an uncollectible invoice, which `is:overdue` never lists.

The base is ledger with the Full layer (`ledger-full`, 4.2.1), unchanged: there is no `repo.patch`. Its
`GET /v1/invoices` takes `status`, `customer`, `page` and `per_page`, and ignores `q`; `ledger invoices list`
has no `--query` and refuses it as an unknown option. The task is a small query language end to end: a
parser with positions, the matching (money, dates, the service clock, the customer's name), the route and its
error body, the command line, and the docs.

The reference adds `src/invoices/search.ts`: `parseInvoiceQuery` reads the query once from left to right
into terms, checking each field when it has been read and each value when it has, and throws
`QuerySyntaxError` with the position; `matchesQuery` checks the terms against an invoice, its customer's name,
its totals and the service clock's date. `InvoiceService.list` takes an optional query and turns it into a
`where` predicate that `InvoiceRepository.matching` applies with the other filters, before paging.
`ApiError` and `errorBody` take extra fields (`position`), which no other error uses. The route reads `q`
(empty means none), and the CLI's `--query` turns a `QuerySyntaxError` into a usage error that names the
position. Totals are compared as exact decimals (`toDecimal(total)` against the number as written).
`docs/api.md` gets a "Searching invoices" section and the `invalid_query` code; the CHANGELOG an entry.

The tests make customers and invoices through the API, on a manual clock that starts on 2026-03-02.
The real date is after every due date in them, so a search that reads the computer's clock finds the wrong
invoices. The CLI tests run `runCli` over the same store and clock. Every target test fails on
the repo because `q` is ignored (every invoice is listed, never a 400) and `--query` is refused.

Instruction sentences quoted below:

- S1: "A query is a list of terms separated by one or more spaces; spaces before the first term and after the last don't matter. An invoice is listed when it matches every term."
- S2: the table of terms, one row each: `status:S`, `is:overdue`, `is:unpaid`, `is:partly_paid`, `customer:TEXT`, `number:TEXT`, `po:TEXT`, `currency:C`, `total:…`, `issued:…`, `due:…`, and "a word or a quoted phrase with no field | whose number, customer's name or PO number contains it".
- S3: "Text is matched ignoring case: `customer:harbour` finds Harbour Coffee."
- S4: "Today is the date, in UTC, of the service's own clock: the clock that stamps everything else the service records, not the computer's."
- S5: "It is compared exactly with the invoice's total, in the invoice's own currency. So `total:1000` lists an invoice of $1,000.00, one of ¥1,000 and one of KWD 1,000.000. N is never rounded to the currency: no USD invoice has a total of 12.345, so `total:12.345` lists none of them, while `total:>12.345` lists a USD invoice of 12.35."
- S6: "A `-` right before a term lists the invoices that the term does not match"
- S7: "A value, or a term with no field, may be put in double quotes so that it can hold spaces, colons and quotes … Inside quotes, `\"` stands for a quote and `\\` for a backslash"
- S8: "An unquoted word with a colon in it is always a field and a value, and the field must be one of those above; to search for text with a colon, quote it."
- S9: the error body `{ "error": { "code": "invalid_query", "message": "…", "param": "q", "position": 7 } }`, "and nothing else in it", and "`position` is a number … counting the characters of the query … from 0", with the six bullets that say where each kind of problem is, among them "The value is the whole of the term after its colon, a `<=` or `..` in it included, so `total:<=ten` is refused at its `<`"
- S10: "When a query has more than one problem, report the one you come to first reading from the left. A value that makes no sense is found before a quote that a later term never closes."
- S11: "`status`, `customer`, `page` and `per_page` work as they do now and combine with `q`: an invoice must match the query and the filters, and the pages go through the invoices that match, newest first, with `total` the number that match."
- S12: "An empty `q`, or one with only spaces, lists every invoice, as if there were no `q`. The list's other errors, and every other error of the API, stay exactly as they are, with no `position`."
- S13: "`ledger invoices list --query 'status:open customer:harbour'` prints the invoices that match, in the table it prints now, and `--status`, `--customer` and `--limit` work with it as they do without it. A query that the API would refuse with `invalid_query` is a usage error: the command exits with status 2, and its message gives where the problem is as `position N`, N counted as in the API."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| terms are ANDed: status, customer name and currency together | target | S1, S2 (`status:`, `customer:`, `currency:` in lower and upper case), S3 |
| a word with no field matches the number, the customer's name or the PO number, ignoring case | target | S2 (last row), S3; two bare words are ANDed |
| quoted values keep their spaces and colons, and escaped quotes and backslashes | target | S7 (`customer:"harbour coffee"`, `"harbour t"`, `"12:30"`, `\"quiet\"`, `ac\\dc`), with a negated quoted value |
| a minus lists the invoices that its term does not match | target | S6; `-issued:2026-03-01..` lists the draft, which has no issue date (S2: drafts "never match") |
| total compares exactly with the invoice's total in its own currency | target | S2 (`total:` with each operator), S5 ($1,000.00, ¥1,000, KWD 1,000.000; 1000.5 lists none) |
| a total with more decimals than the currency has is never rounded to it | target | S5 (`total:12.345` lists the KWD invoice and not USD 12.35; `>12.3449` on KWD 12.345; `<=0.5` lists no ¥1; `total:1.4` lists nothing) |
| an issue date range includes both ends and may be open at either end | target | S2 (`issued:` in all four forms; drafts never match) |
| due dates are searched the same way | target | S2 (`due:`) |
| is:overdue goes by the service's clock, not the computer's | target | S2 (`is:overdue`: open, due before today), S4 (due today is not overdue; the next day it is; paid, void and uncollectible never) |
| is:unpaid and is:partly_paid | target | S2 (open or uncollectible; with a payment and something due) |
| number: and po: match part of the value, ignoring case | target | S2 (`number:`, `po:`; drafts have no number, invoices without a PO never match), S3, S6 |
| a query combines with the status and customer parameters and with pages | target | S11 (q with `customer`, `status`, `per_page`, `page`; `total`; newest first) |
| spaces before, between and after terms don't matter | target | S1 |
| a query that can't be read is a 400 that says where the problem is | target | S8, S9 (unknown field, unclosed quote, bad escape, text after a closing quote, `"` in a word, lone `-`), body shape |
| a value that makes no sense is a 400 at the start of the value | target | S9 (status, `is:`, currency, numbers (`total:>=abc` at its `>`, as the value includes its operator), dates, a range that runs backwards, `..`, empty values, the opening quote of a quoted value, `""`) |
| when a query has several problems the first one from the left is reported | target | S10 |
| ledger invoices list --query lists the invoices that match | target | S4, S13 (the table's header; with `--customer`; with `--limit`, "1 of 3") |
| a query the command line can't read exits 2 and gives the position | target | S13 |
| invoices are listed newest first, a page at a time, as before | keep | S11 ("work as they do now") |
| the status and customer parameters filter as before | keep | S11 |
| an empty query, or one of spaces only, lists every invoice | keep | S12 |
| the list's other errors keep their code and shape | keep | S12 (`status=late`, `per_page`, `page`; a 404 elsewhere: no `position`) |
| each invoice in the list keeps its amounts in its own currency | keep | S11 ("work as they do now"): JPY and KWD totals as strings, as before |
| ledger invoices list prints its table and filters as before | keep | S13 ("in the table it prints now"; `--status`, `--customer`, `--limit` as without it) |
| ledger invoices list refuses a status it doesn't know, as before | keep | S13 |

## solution-alt

Written apart, and built differently: `src/invoices/query.ts` compiles the query straight into closures in one
pass (a `Scanner` class and a table of builders per field, each returning a predicate or the reason its value
makes no sense), with no term list in between. It compares totals by scaling the minor units and the number to
a common number of decimals in `BigInt`, without the `Decimal` module. The route and the CLI filter
`repo.matching(…)` with the predicate and page the result with `paginate`; the repository and the service are
untouched, and the route writes the 400 body itself, so `src/http/errors.ts` is untouched too. Customer names
are looked up once per customer per query. It touches the docs but not the CHANGELOG.

## partial-split-on-spaces

The reference, except that the query is split on spaces first and each piece is read on its own (positions
offset to the whole query). Every rule works within a word, and every error test passes, since an unclosed
quote is still reported at its opening quote; but a quoted value with a space in it never closes. "quoted
values keep their spaces and colons, and escaped quotes and backslashes" fails (target 17/18).

## partial-rounded-totals

The reference, except that `total:N` turns N into an amount of the invoice's currency with `fromDecimal`
(rounding half up to its minor unit) and compares amounts. `total:12.345` then lists a USD invoice of 12.35,
`total:1.4` the ¥1 invoice, and `total:>999.99` misses ¥1,000. Both total tests fail (target 16/18).

## Other half fixes checked

Each was run against the tests and fails, without being kept as a partial:

- `is:overdue` against `new Date()` instead of the service clock: the overdue test and the CLI test fail
  (target 16/18).
- Read all the terms first, then check the values: "when a query has several problems the first one from the
  left is reported" fails (target 17/18).
- Positions counted from 1: the three error tests and the CLI error test fail (target 14/18).
- `is:overdue` that takes uncollectible invoices as well as open ones: the overdue test fails (target 17/18).
- The position of a value that makes no sense counted from its number, after the operator (`total:>=abc` at
  8): the value test fails (target 17/18); the instruction says the value is the whole of the term after its
  colon, a `<=` or `..` in it included.

## Left as they are

- Totals compared as JavaScript numbers (`Number("12.345")` against the total's decimal string) pass every
  test: for amounts of this size both sides round to the same double, so only a number with more than about
  sixteen significant digits could tell them apart, and a test of that would be trivia. The task's point is
  that N is never rounded to the currency, which `partial-rounded-totals` covers.
- Which of two problems inside one term comes first (`status:late"x`, or a bad value right before text after
  its closing quote) is not tested: the instruction's "first from the left" leaves it open.
