# Audit: ts-ledger-credit-notes

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: the ticket now says a voided note's invoice keeps the date it was marked uncollectible. The author had checked each test against the ticket, ran every stage's hidden tests and the visible suite (535 tests, green on repo, solution, solution-alt and both partials).

The repo is the ledger base with the full reports (`ledger` + `ledger-full`), unchanged: a feature task. Credit
notes today are issued and never undone. The ticket asks for voiding one, which reaches far from the credit note
module where the change starts:

- the credit note's own record, repository, route and serializer (`status`, `voided_at`, the endpoint);
- the invoice: its totals, the limit on a new credit note, and a way back from `paid` that the lifecycle table
  does not have (its visible test pins `paid` as final, so the table cannot simply gain the move);
- the event types list, which both `/v1/events?type=` and webhook subscriptions validate against;
- the statement, which already leaves void invoices out;
- the reports' data source, where the pattern to follow lives: period reports leave void invoices out whenever
  they were voided (`invoicesIssuedIn`), and as-of reports keep an invoice voided after the day (`receivables`).

Why a local model is likely to fail: the change starts in the credit note module, and the places it must reach
are spread over five layers. The tempting one-place fix is to filter void notes where every caller gets them,
the repository's `forInvoice` (partial-repo-filter): totals, statements and the balance come out right, but the
list of an invoice's notes loses the void ones and every as-of report forgets a note voided after its day. The
other likely miss is the report source, two directories away, where the existing as-of rule for void invoices has
to be mirrored for credit notes (partial-reports-skipped).

Instruction sentences quoted below:

- V1: "`POST /v1/credit_notes/:id/void` voids an issued credit note and answers `200` with the credit note. Every credit note the API returns now has a `status`, `"issued"` or `"void"`, and `voided_at`: when it was voided (by the service's clock, like `created_at`), `null` while it is issued. A void credit note keeps its number and is still listed by `GET /v1/credit_notes`, with or without `invoice`."
- V2: "Voiding a credit note that is already void is refused with `409` and the code `invalid_state`, and changes nothing. An unknown id is a `404`."
- V3: "A void credit note credits nothing: the invoice's `amount_credited` and `amount_due` leave it out wherever the API shows them (the invoice, the invoice list, the invoices export), and so does the limit on what a new credit note may credit."
- V4: "An invoice that the voided note had paid in full is owed again: it goes back to `open`, or to `uncollectible` if it had been marked uncollectible, with `paid_at` back to `null`, and it counts in the customer's balance again."
- V5: "Voiding records the event `credit_note.voided` (its subject is the credit note), with the same data as `credit_note.issued`. `GET /v1/events?type=credit_note.voided` finds it, and webhook endpoints can subscribe to it."
- V6: "A customer's statement leaves void credit notes out, as it leaves void invoices out."
- V7: "Reports treat a void credit note as they treat a void invoice. Reports over a period (credit notes, credits by reason, collections by month) leave void credit notes out, whenever they were voided. Reports as of a day still count a credit note that was voided after that day, and leave out one voided on or before it."
- K1: "Everything else about credit notes stays as it is, and the API docs and the changelog describe the change."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `a credit note voided by mistake is void, and says when` | target | V1 (the new note's `issued`/`null`; the void reply; GET; both lists) |
| `a void credit note no longer counts in what the invoice is owed` | target | V3 (invoice, list, CSV export; then 190.00 may be credited) |
| `an invoice the voided note had paid is open again` | target | V4 (150 paid, 50 credited, voided: open, 50 due, balance 50.00) |
| `an uncollectible invoice the voided note had paid is uncollectible again` | target | V4 |
| `voiding a void credit note is refused` | target | V2 |
| `voiding is an event, and webhooks can subscribe to it` | target | V5 (the endpoint subscribes to `credit_note.voided` only, and gets one delivery) |
| `a customer's statement leaves void credit notes out` | target | V6 |
| `reports over a period leave void credit notes out, also when voided after the period` | target | V7 (March's credit-notes, credits-by-reason and collections-by-month; voided 2 April) |
| `reports as of a day count a credit note voided after that day, and not one voided by then` | target | V7 (open-invoices as of 9 and 31 March, 1 and 2 April; aged-receivables as of 31 March and 30 April) |
| `a credit note lowers what is due, and crediting the rest settles the invoice` | keep | K1 |
| `a credit note over what is due, or on a paid invoice, is refused` | keep | K1 |
| `a statement shows the credit notes issued` | keep | K1, V6 (issued notes stay) |
| `reports as of a day count the credit notes issued by then` | keep | K1, V7 |
| `the credit notes report lists the notes issued over the period` | keep | K1, V7 |
| `issuing a credit note is an event` | keep | K1, V5 ("the same data as `credit_note.issued`") |

The tests are in `void.target.test.ts` and `void.keep.test.ts`. Each makes its own ledger through `createApp`
with a memory store, a manual clock (moved to 09:00 UTC of each day the test names) and sequential ids, and talks
only to the HTTP API. Measured: repo `GROUP target: 0/9`, `GROUP keep: 6/6`; solution and solution-alt 15/15.

## solution-alt

Written apart from the reference. The totals leave void notes out in `computeTotals` itself rather than in the
invoice service; the credit note service reopens the invoice itself; the statement skips void notes inline; the
report source filters inline in `amountsOn` and `creditNotesIssuedIn`. 15/15.

## partial-repo-filter

Everything but the reports' as-of rule, done in one place: the repository's `forInvoice` leaves void notes out, and
the period source filters them. The invoice's own list of notes loses the void one (`?invoice=`), and as of
31 March the open-invoices report shows the invoice owed in full, though the note was only voided in April.
13/15.

## partial-reports-skipped

The reference without its change to the report source: the period reports still count the void note, and as of
2 April the invoice is still credited in full, so it is not owed. 13/15.
