# Audit: ts-ledger-proration

Reviewed by: independent review, 2026-12-16. Recomputed every expected amount with exact fractions, checked each assertion against the ticket, and ran a variant of my own (the period start kept when a schedule runs, an extra schedule field, float rounding, `last_invoice` moved to the proration invoice), which scores 26/26; a period stepped back from `next_run_on` without the anchor day also passed everything, so the own-period test now covers a schedule on the 31st after its January run (31 January to 27 February).

The repo is the ledger base unchanged. Recurring schedules keep their lines, an interval, an anchor day and
`next_run_on`; nothing changes a schedule's lines today. The work is spread over the recurring service, the
money code (rounding, `allocate`), invoice totals and tax, credit notes, the routes, the CLI and the docs, and
the ticket names none of their files.

The reference adds `src/recurring/proration.ts` (the current period from `next_run_on`, `anchor_day` and the
interval; days left; one half-up rounding with BigInt; the split through the base's `allocate`; the line
text), `RecurringService.changePlan` (prices each plan line as an invoice would, builds the lines, works out
the net with the base's `computeTotals`, issues the credit note first so that a refusal changes nothing, then
saves the new lines), the route, `ledger recurring change`, the API reference, the README, the CHANGELOG and
a visible test.

The traps: rounding each prorated line on its own instead of rounding the plan once and splitting it (the
lines then miss the total by a cent or more); counting the days of the calendar month the change falls in,
or 30-day months, instead of the schedule's own period (anchors on the 15th and the 31st, quarters, years);
stepping back from `next_run_on` without the anchor day (31 January comes out as 28 January); leaving the
change day out of the days left; amounts with two decimals in yen and dinars; a downgrade that
makes a negative invoice, or that saves the new lines before the credit note is refused.

Instruction sentences quoted below:

- P1: "`lines` are the schedule's new lines, given and checked exactly as the `lines` of a new schedule are. `effective_on` is the first day of the new plan, a date (`YYYY-MM-DD`; anything else is a `400 invalid_parameter` on `effective_on`); without it, today. Any other field is refused as other endpoints refuse unknown fields, and a schedule that doesn't exist is a `404`."
- P2: "A change that is accepted replaces the schedule's lines: every invoice the schedule makes after it uses the new ones."
- P3: "A schedule's current period is the period of the last invoice it made: from the day that invoice was made for, to the day before `next_run_on`, both included. Its length is the number of calendar days in that actual period: a monthly period has 28, 29, 30 or 31 days, a quarterly one 90 to 92, a yearly one 365 or 366, and a schedule on the 31st has periods such as 28 February to 30 March."
- P4: "A change whose `effective_on` falls in the current period, from its first day to its last, is prorated. The days left are the days from `effective_on` to the period's last day, both included. A change on the first day leaves every day of the period: the old plan is credited in full and the new one charged in full."
- P5: "Nothing is prorated when the schedule has not made an invoice yet, or when `effective_on` is on or after `next_run_on`: the lines are replaced, and that is all."
- P6: "An `effective_on` before the first day of the current period is a `400` with the error code `invalid_parameter` and the `param` `"effective_on"`, and changes nothing."
- P7: "The credit is the old plan's full amount times the days left, divided by the days in the period, rounded half up to the currency's minor unit: cents for USD, whole yen for JPY, fils (three decimals) for KWD. The charge is worked out the same way from the new plan. Each is rounded once, as a whole." (with "A plan line's full amount is … quantity times unit price, rounded half up …")
- P8: "The credit is then split over the old plan's lines, and the charge over the new plan's lines, in proportion to the lines' full amounts: each line first gets its exact share rounded down to the minor unit, and the units still left over go one each to the lines with the largest remainders, the earlier line first when remainders are equal."
- P9: "The proration has one line for each line of the old plan, in the plan's order, then one for each line of the new plan, in its order. Every one has quantity `1` and its share as unit price: negative for the old plan's lines (the credit), positive for the new plan's (the charge). Their descriptions are `Unused time on <the old line's description> from <effective_on> to <the period's last day>` and `Remaining time on <the new line's description> from <effective_on> to <the period's last day>` … Each keeps its plan line's tax rate."
- P10: "Tax is worked out on these lines as it is on any invoice: line by line, on the line's amount at the line's rate, rounded half up (so a credit line's tax is negative), and none for a tax-exempt customer. The net of the change is the total of these lines with their tax, as an invoice's total is."
- P11: "A net above zero (an upgrade) makes an invoice for the schedule's customer with these lines, so its total is the net. It is finalized at once when the schedule has `auto_finalize`, and left a draft otherwise."
- P12: "A net below zero (a downgrade) makes no invoice. A credit note for the net, as a positive amount, is issued instead on the schedule's last invoice (the one that billed the current period), with the reason `Plan change on <effective_on>`, exactly as `POST /v1/credit_notes` issues one: numbered like every credit note, and the invoice is paid once nothing is left due on it."
- P13: "When that invoice can't take the credit note (it is not open or uncollectible, or less than the credit is due on it), the request is refused with the `409` and the error code that `POST /v1/credit_notes` would answer (`invoice_not_creditable`, `credit_exceeds_due`), and nothing changes: the schedule keeps its old lines and no invoice or credit note is made."
- P14: "A net of exactly zero makes neither."
- P15: the answer: "`period` is the period that was prorated (`end_on` is its last day), or `null` when nothing was. `invoice` and `credit_note` are what the change made, the credit note as `GET /v1/credit_notes/:id` gives it, each `null` when it made none." and the example (`object`, `schedule` "as GET /v1/recurring/:id gives it, with its new lines", `effective_on`, `period` with `start_on`, `end_on`, `days`, `days_left`, `invoice` "as GET /v1/invoices/:id gives it").
- P16: "Like every `POST`, the request takes an `Idempotency-Key`: a retry with the same key and body gets the same answer and changes nothing more."
- P17: "`ledger recurring change ID --lines FILE [--effective-on DATE]` does the same, with the new lines in FILE as a JSON list. It prints one line: the schedule's id, two spaces, and then `invoice <id> <status> <total> <currency>`, `credit note <number> <amount> <currency>` or `no proration`, with amounts written as the API writes them" and "A change that is refused prints `ledger: <why>` on standard error and exits with status 1, as other commands do, and an `--effective-on` that is not a date is a usage error (status 2)."
- P18: "Document the endpoint in the API reference and the command in the README."
- P19: "Everything else about schedules, their runs, invoices and credit notes stays as it is."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| an upgrade in the middle of a month credits the old plan and charges the new one for the days left | target | P2, P3, P4, P7, P9, P11, P15 (31 days, 15 left: -145.16 and 241.94, total 96.78; exact descriptions, quantity `1`, unit price = amount; a draft; the invoice equals `GET /v1/invoices/:id`; the schedule equals `GET /v1/recurring/:id` with the new lines) |
| the days are those of the schedule's own period, not of the calendar month | target | P3, P4, P7 (anchor 15: 15 Jan to 14 Feb, 31 days, 14 left; anchor 31 after one run: 31 Jan to 27 Feb, 28 days, 18 left; anchor 31 after two runs: 28 Feb to 30 Mar, 31 days, 16 left) |
| February, a leap year's February, a quarter and a leap year each have their own number of days | target | P3, P4, P7 (28, 29, 90 and 366 days) |
| the credit is rounded once and split over the plan's lines by largest remainder | target | P7, P8, P9 (200.00 × 19/28 = 135.71 split 67.86, 30.87, 36.98; line by line would give 30.88) |
| the charge is split the same way, the earlier line first among equal remainders | target | P7, P8 (145.16 over three equal lines: 48.39, 48.39, 48.38; a zero line gets 0.00) |
| yen and dinar amounts are rounded to their own minor units | target | P7, P8 (JPY 700 over three lines: 234, 233, 233; KWD -6.048 and 9.677) |
| tax is worked out line by line, and a tax-exempt customer pays none | target | P9, P10 (tax -29.03 and 48.39 at 20%; none when tax-exempt) |
| a schedule that finalizes its invoices gets the proration invoice issued at once | target | P11 |
| a downgrade issues a credit note on the period's invoice instead of a negative invoice | target | P10, P12, P15 (net with tax -116.12; `CN-2026-0001` with the stated reason on the period's invoice, equal to `GET /v1/credit_notes/:id`; that invoice's due falls to 243.88; no invoice made; lines replaced) |
| a downgrade the period's invoice cannot take is refused and changes nothing | target | P13 (a draft: `invoice_not_creditable`; 250.00 paid of 300.00: `credit_exceeds_due`; the schedule unchanged, no credit note, no invoice) |
| a change on the first day of the period credits and charges the whole period | target | P4 (31 of 31 days: -300.00, 500.00) |
| nothing is prorated before the first invoice, nor from the next run on | target | P2, P5, P15 (`period`, `invoice`, `credit_note` all null; the next run bills 500.00) |
| an effective date before the current period is refused | target | P6 |
| a change to a plan of the same value makes neither an invoice nor a credit note | target | P14, P15 (the period is still given) |
| effective_on is today when it is left out | target | P1 |
| a retry with the same Idempotency-Key changes nothing more | target | P16 |
| the lines are checked as a new schedule's are | target | P1 (`lines` empty or missing, `lines[0].quantity`, a bad date on `effective_on`, an unknown field; a 404) |
| ledger recurring change prorates from the command line | target | P17 (an invoice line and a credit note line, exactly; a refusal exits 1 with `ledger: `; a bad date exits 2) |
| the API reference and the README describe plan changes | target | P18 (`change_plan` and `effective_on` in docs/api.md, `recurring change` in the README) |
| schedules are made and run as before, one invoice per period, keeping to the month's end | keep | P19 |
| paused schedules make nothing and a schedule past its end stops | keep | P19 |
| a new schedule's lines are checked | keep | P19, P1 ("checked exactly as the `lines` of a new schedule are") |
| credit notes are issued as before: at most what is due, and a credited invoice is paid | keep | P19 |
| invoice amounts are rounded line by line, with tax per line | keep | P19 |
| a POST retried with the same Idempotency-Key is answered again without acting twice | keep | P19, P16 |
| ledger recurring run makes what is due and says so | keep | P19 |

The tests make everything through the API (`createApp().handle`), with a manual clock on 2026-03-02 and
sequential ids; the CLI test drives `runCli` over a memory store, with the lines in a file under the
temporary folder. They compare amounts as the API writes them, which the ticket fixes (decimal strings with
the currency's decimals). Every expected amount was worked out apart from the code, with exact fractions:
for example 300.00 × 15/31 = 145.161…, 500.00 × 15/31 = 241.935…, 1200.00 × 184/366 = 603.278…. Each period
is reached by running the schedule on its start date, so the tests rely on nothing but `POST /v1/recurring`,
`POST /v1/recurring/run` and the stated rules.

## solution-alt

Written apart from the reference: a `PlanChangeService` of its own in `src/recurring/plan-change.ts`, wired
into `Services` as `planChanges` and served by a new `routes/plan-changes.ts`; the schedule serializer moves
to `serializers/recurring.ts` so both routes share it. It steps back from `next_run_on` with its own month
arithmetic, counts days from UTC milliseconds, rounds with `(2n·n + d) / 2d`, splits with its own
largest-remainder loop (not `allocate`), and adds up the net itself with `taxFor` per line. For a downgrade it
checks the period's invoice before anything is written and only then issues the credit note. The CLI command
lives in `cli/plan.ts`. It touches the API reference and the README in its own words, and adds one visible
test. It scores 26/26.

## partial-round-each-line

The reference, but each plan line is prorated and rounded on its own, with no split: what a hurried agent
writes first. Single-line plans come out right, so most tests pass. Fails "the credit is rounded once and split
over the plan's lines by largest remainder" (30.88 for 30.87, total 67.85), "the charge is split the same way,
the earlier line first among equal remainders" (48.39 three times) and "yen and dinar amounts are rounded to
their own minor units" (233 yen three times, 699 for 700): target 16/19, keep 7/7.

## partial-calendar-month

The reference, but the days are those of the calendar month the change falls in (days in that month, and
days left to its end), as if every period were a calendar month. Right for monthly schedules on the 1st, so the
upgrade, split, currency, tax and downgrade tests pass. Fails "the days are those of the schedule's own period,
not of the calendar month" and "February, a leap year's February, a quarter and a leap year each have their
own number of days": target 17/19, keep 7/7.
