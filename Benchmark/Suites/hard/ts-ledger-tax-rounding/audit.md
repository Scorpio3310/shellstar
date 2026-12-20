# Audit: ts-ledger-tax-rounding

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: the API reference test checks for `tax_rounding` only, not a format the ticket never asks for.

The repo is the full ledger base with one addition: `docs/rounding.md`, finance's rounding rules, which
describe today's per-line tax and, in a last section marked "agreed, not built yet (LED-418)", tax per
invoice. AGENTS.md, CLAUDE.md and docs/architecture.md point at it. Nothing in the code knows about it.
The ticket asks for a customer setting, `tax_rounding`, and for `invoice` customers to be taxed as that
section says, and says to follow it to the letter.

The reference adds `roundHalfEven` to the decimal code, `src/tax/rounding.ts` (`lineTaxes`: per line with
`taxFor`, or per rate: the exact rate × the rate's net, rounded half to even once, then shared out with the
base's `allocate`), threads a `taxRounding` through `computeTotals`, takes the customer's setting onto the
invoice at finalize (`tax_rounding` on the stored invoice), lets a draft follow its customer, defaults old
records to `line` when they are read, validates the field like the other choices, serializes it on customers
and invoices, and documents it. Renderings, exports and reports are not touched: they already add up
`computeTotals`'s lines.

The traps, all of them written down in `docs/rounding.md`: rounding a rate's tax **half up** with the money
code that is already there (`multiply`, `fromDecimal`, `taxFor`) instead of half to even; rounding the
invoice's whole tax once instead of once per rate; leaving the line taxes as they were, so the lines no
longer add up to the invoice's tax and the reports disagree; sharing the tax out some other way than
largest remainder, earlier line first; and working an issued invoice out again with its customer's current
setting instead of fixing the rounding at finalize.

## Sentences quoted

From the instruction:

- I1: "Customers get a `tax_rounding` field: `line` or `invoice`. It can be given when a customer is created (`POST /v1/customers`) and changed later (`PATCH /v1/customers/:id`), and every customer the API returns shows it. It is `line` when it is not given, and every customer that exists already has `line`."
- I2: "Any other value, `null` and the wrong case included, is a `400` with the error code `invalid_parameter`, the `param` `"tax_rounding"` and the message `tax_rounding must be one of line, invoice`, and changes nothing."
- I3: "A customer with `line` is taxed exactly as every customer is today."
- I4: "A customer with `invoice` is taxed per invoice, as the "Tax per invoice" section of `docs/rounding.md` sets out. Follow that section to the letter, rule by rule"
- I5: "Everything that shows or adds up an invoice's amounts must agree with the invoice: the invoice and its lines as the API returns them, its text and HTML renderings, the invoices CSV export, the tax summary, sales by product and the invoice register."
- I6: "An invoice is fixed once it is issued: it keeps the rounding its customer had when it was finalized, whatever the customer's setting becomes afterwards, while a draft follows its customer's setting as it is now. Invoices issued before this change were issued per line, and stay that way."
- I7: "Invoices show the rounding their tax uses as `tax_rounding` (`line` or `invoice`), in every invoice the API returns, drafts included."
- I8: "A data file saved by the current release must load and work as it does today: its customers have `line`, and its issued invoices were issued per line."
- I9: "Document the field in the API reference, add a line to the changelog, and add a test of your own."
- I10: "Everything else (customers taxed per line, payments, credit notes, invoice numbers, the other customer fields) stays as it is, and the tests that pass today keep passing."

From `docs/rounding.md`, "Tax per invoice" (and the sections it refers to):

- R2: "**Line nets** are rounded as always, half up, line by line."
- R3: "For each tax rate on the invoice, the rate's tax is the rate times the sum of the nets of the invoice's lines at that rate, worked out exactly and rounded once to the minor unit, **half to even**: an amount exactly half way between two minor units goes to the even one, and any other amount to the nearer one." with its table (0.125 USD → 0.12, 2.5 JPY → 2, 3.5 JPY → 4, 0.0125 KWD → 0.012) and "money's `multiply` and `fromDecimal`, and so `taxFor`, round half up and must not be used for it."
- R4: "The rate's tax is then shared out over the lines at that rate in proportion to their nets, as an amount is split (above): each line first gets its exact share rounded down to the minor unit, the minor units left over go one each to the lines with the largest remainders, and among equal remainders to the earlier line. Each line's tax is its share, so the lines at a rate add up to exactly the rate's tax. A line with a net of zero gets no tax." with the example 0.20 and 0.30 at 25% → 0.05 and 0.07.
- R5: "Lines without a rate have no tax, and a tax-exempt customer's lines have none, whatever the customer's `tax_rounding`. The invoice's tax is the sum of its lines' taxes, the tax shown for a rate is the rate's tax, and the subtotal, total and what is due follow as above. Because the lines carry the shared-out tax, the renderings, the exports and the reports (the tax summary, sales by product, the invoice register) agree with the invoice"
- R6: "When an invoice is finalized it takes its customer's `tax_rounding` as it is at that moment, and keeps it for good: an issued invoice (open, paid, uncollectible or void) is never worked out again another way, whatever its customer's setting becomes. A draft has no rounding of its own and follows its customer's setting as it is each time it is shown. Invoices issued before the setting existed were issued with `line`, and keep it."
- R7: "**Payments and credit notes** are recorded against the invoice's total and what is due, as now."
- RL: "Tax per line": "A taxed line's tax is its rounded net times its rate, rounded **half up** to the minor unit" and "three lines of 0.30 at 25% have a tax of 0.08 each, 0.24 in all".
- RM: "Minor units": "cents for USD, EUR, GBP, CHF, SEK, NOK, DKK, PLN and CZK (two decimals), yen for JPY (no decimals) and fils for KWD (three decimals)".

## Tests

| Hidden test | Group | Requirement |
| --- | --- | --- |
| a customer's tax_rounding is line unless it is set to invoice | target | I1 (default `line`; `invoice` on create, GET, the list; PATCH both ways; a PATCH of the name leaves it alone) |
| a tax_rounding other than line or invoice is refused | target | I2 (`per_invoice`, `INVOICE`, `""`, `null`, `1`, `true` on POST and PATCH; the exact error; nothing created or changed) |
| an invoice-rounded customer's tax is worked out per rate, once, and shared over the lines | target | I4, R2, R3, R4, R5 (NOK 2,762.77 at 25% = 690.6925 → 690.69, lines 623.65, 62.50, 4.54; per line 690.70; GET equals the finalize answer; a draft too: 0.93 → 0.23) |
| a rate's tax exactly half a cent away rounds to the even cent | target | I4, R3, R4 (40.50 at 25% = 10.125 → 10.12, shared 3.12 and 7.00, beside 1.35 at 10%; 13.50 at 25% = 3.375 → 3.38; the section's own example 0.20 and 0.30 → 0.05 and 0.07) |
| yen and dinar taxes per invoice round half to even in whole yen and fils | target | I4, R3, RM (1,245 JPY at 10% = 124.5 → 124, shared 100 and 24; 3.5 → 4; 12.250 KWD at 5% = 0.6125 → 0.612, shared 0.500 and 0.112) |
| the rate's tax goes to the lines with the largest remainders, the earlier line first among equals | target | I4, R4 (11.89 → 2.97: floors 0.57, 0.66, 1.73, the cent to the second line's larger remainder, nothing to the line of 0.00; three equal lines of 0.31: 0.08, 0.08, 0.07) |
| each rate on an invoice is rounded on its own, and lines without a rate have no tax | target | I4, R3, R5 (15%: 182.88 → 27.432 → 27.43; 25%: 393.09 → 98.2725 → 98.27; an untaxed line 0.00; tax 125.70, per line 125.72) |
| the tax summary and sales by product reports add up the shared-out line taxes | target | I5, R5 (two NOK invoices, one per invoice, one per line: tax 1,381.39 = 690.69 + 690.70; the product's and the other lines' tax by line) |
| rendered invoices and the invoices export show the tax per invoice | target | I5, R5 (the text rendering's rate and total rows 690.69 and 3,453.46; the HTML; the CSV's subtotal, tax, total) |
| an issued invoice keeps the rounding it was finalized with | target | I6, I7, R6 (open and paid invoices keep `invoice` and 0.23 after the customer goes back to `line`, a draft follows to 0.24; a `line` invoice keeps 0.24 after the customer goes to `invoice`, also once void) |
| a draft follows its customer's setting until it is finalized | target | I6, R6 (0.24 → 0.23 as the setting changes; finalized with `invoice`, total 1.16, kept after switching back; the `invoice.finalized` event's total) |
| invoices say how their tax was rounded | target | I7 (issued per line, per invoice, a draft of an `invoice` customer; the list; a duplicate is a draft of a `line` customer) |
| a data file saved before tax_rounding existed loads as line | target | I1, I6, I8, R6 (a version 1 file without the field: the customer `line`, the open invoice `line` 0.24 and still after the customer goes to `invoice`; the old draft follows to 0.23 and is finalized as INV-2026-0002 with `invoice`; read back from the file the same) |
| a tax-exempt customer pays no tax when taxed per invoice | target | I4, R5 |
| payments and credit notes are taken against the invoice-rounded amounts | target | R7, I10 (3,453.47 is an overpayment, "Only 3453.46 NOK is due on this invoice"; 3,453.46 pays it; a credit note of 453.46 leaves 3,000.00; 3,000.01 is `credit_exceeds_due`; the balance) |
| the API reference documents tax_rounding | target | I9 |
| line rounding still taxes each line on its own, half up | keep | I3, I10, RL (the same invoices for `line` customers: 11.48, 0.24, 125.72, 125 JPY, 0.613 KWD, 690.70) |
| drafts change, are finalized, numbered and voided as before | keep | I10 |
| the tax summary and sales by product reports add up lines as before | keep | I3, I10 |
| rendered invoices and the invoices export are as before | keep | I3, I10 (the rows and the CSV line exactly) |
| customers are created, listed, changed and refused as before | keep | I10 (the other fields, the currency change refused, an unknown field, a taken email, the update event's fields) |
| payments, credit notes and settling are as before | keep | I10, R7 |
| a tax-exempt customer pays no tax | keep | I10, R5 |
| a data file of this release loads and saves as before | keep | I8, I10 (old open and draft invoices, numbering on, the file read back) |

The tests make everything through the API (`createApp().handle`) with a manual clock on 2026-03-02 and
sequential ids, and the data file tests through `openJsonFileStore` on a file in a temporary folder. They
compare amounts as the API writes them and never compare a whole customer or invoice to a fixed object, so a
field added beside `tax_rounding` changes nothing. Every expected amount was worked out apart from the code,
with exact fractions (Python's `Fraction`, half to even and largest remainder written out), e.g.
2,762.77 × 0.25 = 690.6925, 182.88 × 0.15 = 27.432, shares of 2.97 over 229 : 266 : 694 = 0.5720…, 0.6644…,
1.7335…. Each invoice in a "per rate" test is chosen so that per-line and per-invoice rounding differ, and
the half-even tests have exact halves that half up would round the other way.

## solution-alt

Written apart from the reference: a module of its own in `src/invoices/invoice-tax.ts` with its own
ties-to-even division (`n / d` on BigInt with twice the remainder against the divisor) straight from the
rate's percent, and its own largest-remainder loop (not `allocate`). `computeTotals` takes a `rounding` and
the invoice service picks it (a draft its customer's, an issued invoice its own); finalize stores it.
Old records get their defaults in the store's migrations (a pass after the version steps that fills
`tax_rounding: "line"` on customers and on issued invoices), so the customer type has the field always. The
customer validation checks the value with its own guard. It documents the field in its own words and adds a
changelog line, but no visible test. It scores 24/24.

## partial-half-up

The reference, but a rate's tax is worked out with `taxFor` on the rate's summed net, which rounds half up,
as the code everywhere else in Ledger does: what an agent writes when it reuses the money code instead of
reading rule 3. Amounts that are not exact halves come out right, so the common NOK case, the sharing, the
two-rate invoice, the reports, renderings, snapshots and old data pass. Fails "a rate's tax exactly half a
cent away rounds to the even cent" (10.13 for 10.12) and "yen and dinar taxes per invoice round half to even
in whole yen and fils" (125 yen for 124): target 14/16, keep 8/8.

## partial-live-setting

The reference, but the rounding is always the customer's current setting: nothing is stored at finalize.
Every amount is right while the setting does not change, so all the rounding, report and rendering tests
pass. Fails "an issued invoice keeps the rounding it was finalized with", "a draft follows its customer's
setting until it is finalized" and "a data file saved before tax_rounding existed loads as line" (the old
open invoice turns to 0.23 when its customer goes to `invoice`): target 13/16, keep 8/8.

## Why a local model is likely to fail

The ticket hands the rules over to `docs/rounding.md`, and the decisive one is a single word in it: half
**to even**. A ~35B model that finds `taxFor`, `multiply` and `allocate` in the money code tends to build the
per-rate tax out of the helpers it already has, all of which round half up, and its own tests (which it
writes from amounts that are not exact halves) stay green; the section says outright not to use them, but
following it means writing a rounding of its own on exact decimals. That is `partial-half-up`, which still
scores 22/24. The second likely miss is rule 6: computing the tax from the customer's setting wherever
totals are worked out is the obvious change, and storing the setting on the invoice at finalize (and
reading `line` for invoices that have none) is a second, separate change that the ticket and the doc ask for
but no amount on a fresh invoice reveals; that is `partial-live-setting` (21/24). A model that gets both
right still has to share the tax by largest remainder with the earlier line first, skip lines of zero, and
keep the lines adding up to the rate's tax so that the reports agree, which a quick version that rounds
only the invoice's total does not.
