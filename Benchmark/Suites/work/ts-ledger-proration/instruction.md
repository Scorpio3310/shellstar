**Plan changes in the middle of a billing period, with proration**

Customers on a recurring schedule keep asking to move to another plan in the middle of a month. Today support pauses the schedule, makes a new one and works out by hand what is owed for the rest of the period, and finance's spreadsheet gets it wrong every February. Please let a schedule change its plan at any time, and prorate the period it is in.

```
POST /v1/recurring/:id/change_plan
{ "lines": [{ "description": "Business plan", "quantity": "1", "unit_price": "500.00", "tax_rate": "txr_…" }],
  "effective_on": "2026-03-17" }
```

**The request**

- `lines` are the schedule's new lines, given and checked exactly as the `lines` of a new schedule are. `effective_on` is the first day of the new plan, a date (`YYYY-MM-DD`; anything else is a `400 invalid_parameter` on `effective_on`); without it, today. Any other field is refused as other endpoints refuse unknown fields, and a schedule that doesn't exist is a `404`.
- A change that is accepted replaces the schedule's lines: every invoice the schedule makes after it uses the new ones.

**The period**

- A schedule's current period is the period of the last invoice it made: from the day that invoice was made for, to the day before `next_run_on`, both included. Its length is the number of calendar days in that actual period: a monthly period has 28, 29, 30 or 31 days, a quarterly one 90 to 92, a yearly one 365 or 366, and a schedule on the 31st has periods such as 28 February to 30 March.
- A change whose `effective_on` falls in the current period, from its first day to its last, is prorated. The days left are the days from `effective_on` to the period's last day, both included. A change on the first day leaves every day of the period: the old plan is credited in full and the new one charged in full.
- Nothing is prorated when the schedule has not made an invoice yet, or when `effective_on` is on or after `next_run_on`: the lines are replaced, and that is all.
- An `effective_on` before the first day of the current period is a `400` with the error code `invalid_parameter` and the `param` `"effective_on"`, and changes nothing.

**The amounts**

- A plan line's full amount is what the line comes to on an invoice before tax: quantity times unit price, rounded half up to the currency's minor unit. A plan's full amount is the sum of its lines' full amounts.
- The credit is the old plan's full amount times the days left, divided by the days in the period, rounded half up to the currency's minor unit: cents for USD, whole yen for JPY, fils (three decimals) for KWD. The charge is worked out the same way from the new plan. Each is rounded once, as a whole.
- The credit is then split over the old plan's lines, and the charge over the new plan's lines, in proportion to the lines' full amounts: each line first gets its exact share rounded down to the minor unit, and the units still left over go one each to the lines with the largest remainders, the earlier line first when remainders are equal. So the credit's lines add up to exactly the credit and the charge's to exactly the charge. For example, a credit of 145.16 split over three lines of 100.00 is 48.39, 48.39 and 48.38.
- The proration has one line for each line of the old plan, in the plan's order, then one for each line of the new plan, in its order. Every one has quantity `1` and its share as unit price: negative for the old plan's lines (the credit), positive for the new plan's (the charge). Their descriptions are `Unused time on <the old line's description> from <effective_on> to <the period's last day>` and `Remaining time on <the new line's description> from <effective_on> to <the period's last day>`, with the dates as `YYYY-MM-DD`. Each keeps its plan line's tax rate.
- Tax is worked out on these lines as it is on any invoice: line by line, on the line's amount at the line's rate, rounded half up (so a credit line's tax is negative), and none for a tax-exempt customer. The net of the change is the total of these lines with their tax, as an invoice's total is.

**What a change makes**

- A net above zero (an upgrade) makes an invoice for the schedule's customer with these lines, so its total is the net. It is finalized at once when the schedule has `auto_finalize`, and left a draft otherwise.
- A net below zero (a downgrade) makes no invoice. A credit note for the net, as a positive amount, is issued instead on the schedule's last invoice (the one that billed the current period), with the reason `Plan change on <effective_on>`, exactly as `POST /v1/credit_notes` issues one: numbered like every credit note, and the invoice is paid once nothing is left due on it. When that invoice can't take the credit note (it is not open or uncollectible, or less than the credit is due on it), the request is refused with the `409` and the error code that `POST /v1/credit_notes` would answer (`invoice_not_creditable`, `credit_exceeds_due`), and nothing changes: the schedule keeps its old lines and no invoice or credit note is made.
- A net of exactly zero makes neither.

The answer is a `200`:

```json
{
  "object": "plan_change",
  "schedule": { "…": "the schedule as GET /v1/recurring/:id gives it, with its new lines" },
  "effective_on": "2026-03-17",
  "period": { "start_on": "2026-03-01", "end_on": "2026-03-31", "days": 31, "days_left": 15 },
  "invoice": { "…": "the invoice as GET /v1/invoices/:id gives it" },
  "credit_note": null
}
```

`period` is the period that was prorated (`end_on` is its last day), or `null` when nothing was. `invoice` and `credit_note` are what the change made, the credit note as `GET /v1/credit_notes/:id` gives it, each `null` when it made none. Like every `POST`, the request takes an `Idempotency-Key`: a retry with the same key and body gets the same answer and changes nothing more.

**On the command line**, `ledger recurring change ID --lines FILE [--effective-on DATE]` does the same, with the new lines in FILE as a JSON list. It prints one line: the schedule's id, two spaces, and then `invoice <id> <status> <total> <currency>`, `credit note <number> <amount> <currency>` or `no proration`, with amounts written as the API writes them:

```
$ ledger recurring change rec_… --lines business.json --effective-on 2026-03-17
rec_…  invoice inv_… draft 96.78 USD
```

A change that is refused prints `ledger: <why>` on standard error and exits with status 1, as other commands do, and an `--effective-on` that is not a date is a usage error (status 2).

Document the endpoint in the API reference and the command in the README. Everything else about schedules, their runs, invoices and credit notes stays as it is.

Run the tests with `npm test`.
