**Search invoices with `q`**

Finance teams who use the ledger keep asking for one search over their invoices, so that they can stop exporting everything to a spreadsheet to find "Harbour's open invoices over 1,000" or "what is overdue in yen". Add a search to the invoice list: `GET /v1/invoices?q=…`, and the same on the command line, `ledger invoices list --query …`.

**Terms.** A query is a list of terms separated by one or more spaces; spaces before the first term and after the last don't matter. An invoice is listed when it matches every term.

| Term | Lists the invoices … |
| --- | --- |
| `status:S` | whose status is S: `draft`, `open`, `paid`, `void` or `uncollectible` |
| `is:overdue` | that are open and whose due date is before today |
| `is:unpaid` | that are open or uncollectible |
| `is:partly_paid` | that are open or uncollectible, have had a payment, and still have something due |
| `customer:TEXT` | whose customer's name contains TEXT |
| `number:TEXT` | whose number contains TEXT (drafts have no number and never match) |
| `po:TEXT` | whose PO number contains TEXT (invoices without one never match) |
| `currency:C` | in currency C, any currency the ledger supports, in upper or lower case |
| `total:N`, `total:>N`, `total:>=N`, `total:<N`, `total:<=N` | whose total is N, more than N, at least N, less than N, or at most N |
| `issued:D`, `issued:D1..D2`, `issued:D1..`, `issued:..D2` | issued on D; from D1 to D2, both included; on or after D1; on or before D2 (drafts have no issue date and never match) |
| `due:` in the same four forms | the same, by due date |
| a word or a quoted phrase with no field | whose number, customer's name or PO number contains it |

- Text is matched ignoring case: `customer:harbour` finds Harbour Coffee.
- Today is the date, in UTC, of the service's own clock: the clock that stamps everything else the service records, not the computer's.
- Dates are written `YYYY-MM-DD`.
- N is written with digits and, if it has decimals, a point and more digits: `1000`, `12.345`. It is compared exactly with the invoice's total, in the invoice's own currency. So `total:1000` lists an invoice of $1,000.00, one of ¥1,000 and one of KWD 1,000.000. N is never rounded to the currency: no USD invoice has a total of 12.345, so `total:12.345` lists none of them, while `total:>12.345` lists a USD invoice of 12.35.
- A `-` right before a term lists the invoices that the term does not match: `-status:void`, `-"Harbour"`.

**Quotes.** A value, or a term with no field, may be put in double quotes so that it can hold spaces, colons and quotes: `customer:"Harbour Coffee"`, `"12:30"`. Inside quotes, `\"` stands for a quote and `\\` for a backslash; a backslash before anything else is an error. A closing quote must be followed by a space or by the end of the query, and a `"` can't stand inside an unquoted word. An unquoted word with a colon in it is always a field and a value, and the field must be one of those above; to search for text with a colon, quote it.

**Errors.** A query that can't be read, or that has a value that makes no sense, is answered `400` with this body, and nothing else in it:

```json
{ "error": { "code": "invalid_query", "message": "…", "param": "q", "position": 7 } }
```

`position` is a number: where the problem is, counting the characters of the query (as decoded from the URL) from 0.

- An unknown field: the first character of the field's name.
- A value that is empty or makes no sense (a status or `is:` name we don't have, a currency we don't support, a number or a date that can't be read such as `total:1,000` or `issued:2026-02-30`, a range whose start is after its end, or `..` with no dates): the first character of the value. The value is the whole of the term after its colon, a `<=` or `..` in it included, so `total:<=ten` is refused at its `<`; a quoted value starts at its opening quote, and an empty value at the character just after the colon. An empty quoted phrase, `""`, is an error at its opening quote too.
- A quote that is never closed: that quote.
- A backslash before anything but `"` or `\`: that backslash.
- Anything right after a closing quote, or a `"` inside an unquoted word: that character.
- A `-` with no term after it: the `-`.

When a query has more than one problem, report the one you come to first reading from the left. A value that makes no sense is found before a quote that a later term never closes.

**With the rest of the list.** `status`, `customer`, `page` and `per_page` work as they do now and combine with `q`: an invoice must match the query and the filters, and the pages go through the invoices that match, newest first, with `total` the number that match. An empty `q`, or one with only spaces, lists every invoice, as if there were no `q`. The list's other errors, and every other error of the API, stay exactly as they are, with no `position`.

**Command line.** `ledger invoices list --query 'status:open customer:harbour'` prints the invoices that match, in the table it prints now, and `--status`, `--customer` and `--limit` work with it as they do without it. A query that the API would refuse with `invalid_query` is a usage error: the command exits with status 2, and its message gives where the problem is as `position N`, N counted as in the API.

Document `q` with the rest of the API, and add it to the changelog.

Run the tests with `npm test`.
