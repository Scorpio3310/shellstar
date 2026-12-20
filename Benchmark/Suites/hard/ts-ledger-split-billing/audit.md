# Audit: ts-ledger-split-billing

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: the ticket now says the methods are methods of their classes, as the test that watches them needs.

The repo is the ledger base unchanged. `InvoiceService` (`src/invoices/service.ts`, 258 lines) reads invoices and
works out their amounts, makes and edits drafts, and issues, voids, writes off and settles them; its private
`#lines` checks and prices lines and draws their ids in the same loop. `RecurringService.create` stores a
schedule's lines without checking products or tax rates, so a bad line only fails at the run. The ticket is
directed on purpose (it names the modules to make, so `directed` is in its tags): it fixes the layout, the
constructors and the method names, because the hidden tests use the parts directly.

The reference moves the code as it is: `pricing.ts` (`checkLines`, the old `#lines` without the id;
`priceLines`, `checkLines` plus an id per line), `reader.ts` (`InvoiceReader` and the `InvoiceDetails` type),
`drafts.ts` (`InvoiceDrafts`), `issuing.ts` (`InvoiceIssuing`, with an `InvoiceReader` of its own for amounts),
and `service.ts` becomes a facade of one-line methods over `reader`, `drafts` and `issuing`, re-exporting the
type. `RecurringService.create` calls `checkLines` after its customer checks and before it draws the schedule's
id. It also describes the parts in docs/architecture.md, the check in docs/api.md and the CHANGELOG, and adds
a visible test.

Instruction sentences quoted below:

- S1: "`checkLines(deps, lines, currency, offset = 0)` checks and prices lines as a request gives them (`NewLine`s), in `currency`, exactly as an invoice's lines are checked and priced today. A product line takes the product's name, its price in the currency and its tax rate wherever the line leaves them out."
- S2: "A product that does not exist, is no longer sold or has no price in the currency, a tax rate that does not exist or is no longer in use, and a line with neither a description and a unit price nor a product throw the `ValidationError` an invoice gives today, with the same message and field, naming the line by its place counted from `offset`: with an offset of 2, the second line's tax rate is `lines[3].tax_rate`."
- S3: "It returns one object per line, in order, with exactly the fields an invoice line stores apart from its id: `description`, `quantity`, `unit_price`, `tax_rate_id` and `product_id` (`null` when the line has no product). It writes nothing to the store and asks `deps.ids` for nothing."
- S4: "`priceLines(deps, lines, currency, offset = 0)` returns the lines as `checkLines` gives them, each with an `id` from `deps.ids.next("li")`, in order: the lines an invoice stores."
- S5: "`src/invoices/reader.ts` exports `InvoiceReader`, with the methods `get`, `totalsFor`, `details` and `list`, and the invoice repository as `repo`."
- S6: "`src/invoices/drafts.ts` exports `InvoiceDrafts`, with `create`, `update`, `duplicate`, `addLine`, `removeLine` and `deleteDraft`. They price lines with `priceLines`."
- S7: "`src/invoices/issuing.ts` exports `InvoiceIssuing`, with `finalize`, `void`, `markUncollectible` and `settle`."
- S8: "Each part is a class built from the deps alone, `new InvoiceReader(deps)`, and its methods take and return what `InvoiceService`'s methods of the same names take and return today. The parts work on their own: a draft made by an `InvoiceDrafts` and finalized by an `InvoiceIssuing`, each built from the same deps as the app, is the same invoice, with the same ids, number, dates, amounts and events, as one made and finalized through the API."
- S9: "It is still built with `new InvoiceService(deps)`, still has its fourteen methods and `repo`, and the module still exports the `InvoiceDetails` type. It holds its three parts as `reader`, `drafts` and `issuing`"
- S10: "and keeps no logic of its own: each of its methods calls the method of the same name on the part that does that job, with the same arguments, and gives back what that call returns."
- S11: "Everything else stays exactly as it is: every endpoint and command, the ids records get, the error codes, messages and `param`s, the events and their data, and every amount."
- S12: "`POST /v1/recurring` checks the schedule's lines with `checkLines`, in the customer's currency, after the customer is checked as today (a customer that does not exist is still a `400` on `customer`, an archived one still a `409 customer_archived`)."
- S13: "A line that an invoice for that customer would refuse is refused the same way: a `400` with the same error body (`invalid_parameter`, the same message and the same `param`) that `POST /v1/invoices` gives for the same customer and lines."
- S14: "A refused schedule is not made and uses no id."
- S15: "A schedule that is accepted keeps its lines as they were sent, so a product's price is still looked up at each run, and making it uses no line ids."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| checkLines prices product lines in the currency it is given and makes nothing | target | S1, S3 (EUR price of a product priced in USD and EUR; the product's name and tax rate; a product line's own price kept; no `deps.ids.next` call; `store.data()` unchanged) |
| checkLines refuses what an invoice refuses, naming each line by its place from the offset | target | S2, S3 (every error with its exact message and `field`: `lines[3].product` at offset 2, `lines[7].tax_rate` at offset 5; no id asked for) |
| priceLines gives each checked line an id, in order | target | S4 (`li_000001`, `li_000002`, then `li_000003`, one `li` id per line) |
| InvoiceReader reads invoices and works out their amounts on its own | target | S5, S8 (3 × 33.333 = 100.00 with 20.00 tax, 20.00 paid; `details` equal to the service's; `list` by status; `repo.findByNumber`) |
| InvoiceDrafts makes, changes, copies and deletes drafts on its own | target | S6, S8, S11 (ids `inv_`/`li_` as the API gives them, product prices in EUR, `lines[1].tax_rate` on `addLine`, the copy keeps products, `invoice.created` events) |
| InvoiceIssuing issues, voids, writes off and settles invoices on its own | target | S7, S8, S11 (number, issue and due dates on 14-day terms; a zero invoice paid at once; `has_payments`; `settle` after a payment; the events and their data in order) |
| InvoiceService is made of a reader, drafts and issuing, and keeps its repository | target | S9 (`reader`, `drafts`, `issuing` are instances of the three classes, also for `new InvoiceService(deps)`; `repo` finds what the parts made) |
| InvoiceService hands every reading call to its reader | target | S10 (`get`, `totalsFor`, `details`, `list`) |
| InvoiceService hands every change to a draft to its drafts | target | S10 (`create`, `update`, `addLine`, `removeLine`, `duplicate`, `deleteDraft`) |
| InvoiceService hands issuing, voiding, writing off and settling to its issuing | target | S10 (`finalize`, `markUncollectible`, `void`, and `settle` with nothing paid and once paid) |
| a schedule with a tax rate that does not exist is refused as an invoice with the same lines is | target | S12, S13, S14 (`{"code": "invalid_parameter", "message": "No such tax rate: txr_gone", "param": "lines[1].tax_rate"}`, equal to the invoice's; no schedule) |
| a schedule naming a product that is gone, not sold or not priced in the customer's currency is refused | target | S12, S13, S14 (an EUR customer: unknown product, retired product, a product priced only in USD; each body equal to the invoice's) |
| a tax rate no longer in use is refused, also when the line takes it from its product | target | S13, S14 (`Tax rate … is no longer in use`, on the line's own rate and on the product's) |
| a refused schedule makes nothing and uses no id | target | S14 (the next schedule is `rec_000001`; the next invoice's line is `li_000001`) |
| a draft is made, changed and issued as before, with the same ids, amounts and events | keep | S11 (ids, lines, amounts in GBP, PATCH, lines added and removed, finalize on 14-day terms, the event ids and data) |
| a draft's lines are checked as before | keep | S11 (each error's status, code, message and `param`; `invalid_state`, `no_lines`, `customer_archived`) |
| an invoice that comes to nothing is paid when it is issued | keep | S11 (`invoice.finalized` then `invoice.paid`) |
| payments and credit notes settle an invoice, and voiding and writing off keep their rules | keep | S11 |
| duplicating copies the lines as they were, products and all | keep | S11 (the old price, not the product's new one) |
| InvoiceService is still made from deps and used as before | keep | S9, S11 (every method, `repo`, the keys of `details`) |
| a schedule keeps its lines as sent, is priced again at each run, and making it uses no line ids | keep | S15, S11 (the schedule's lines as sent; the first run's invoice has `li_000001`, `li_000002`; a new price at the next run) |
| a schedule's customer is checked before anything else, as before | keep | S12 (a missing customer and an archived one, with lines that are bad too) |

The tests build a memory store, a manual clock on 2026-03-02 and sequential ids, and use the app's own deps
for the parts, so that ids, numbers and events can be compared exactly. Every target test fails untouched: the
four modules do not exist, and the schedules with bad lines are accepted. Every keep test passes untouched.
The delegation tests wrap the parts' prototype methods before the app is made (so a facade that binds its
methods in the constructor passes too) and look only at the calls made while the service's method ran, on the
instance the service exposes; a part that calls another of its own methods (a `finalize` that settles through
`settle`) does not disturb them. Expected: repo `GROUP target: 0/14`, `GROUP keep: 8/8`; solution and
solution-alt 22/22; the tests take well under a second.

## solution-alt

Written apart from the reference: `checkLines` is a loop with helpers of its own (`productFor`, `checkRate`)
that read the store's collections directly; `priceLines` draws the ids with `Object.assign`. `InvoiceReader`
builds its repositories as it needs them. `InvoiceDrafts` has private `#draft` and `#save` helpers and
`duplicate` sets the product ids on the copy in place. `InvoiceIssuing` records events through one helper and
checks for payments on the store. The facade's `repo` is a getter over the reader's, and its methods are
written on one line each. The schedule check is a private method of `RecurringService`. It changes the API
reference and the CHANGELOG in its own words, not the architecture notes, and adds no visible test. 22/22.

## partial-copied-not-moved

The four modules exactly as the reference has them, the schedule check, the docs and the visible test, and
`InvoiceService` given its `reader`, `drafts` and `issuing`, but its own old method bodies kept instead of
calling them: what a hurried refactor leaves, copied, not moved. Everything works, so the visible suite and
every behaviour test pass. Fails "InvoiceService hands every reading call to its reader", "InvoiceService hands
every change to a draft to its drafts" and "InvoiceService hands issuing, voiding, writing off and settling to
its issuing": target 11/14, keep 8/8.

## partial-check-uses-ids

The reference, but `pricing.ts` is the old `#lines` moved verbatim into `priceLines`, ids and all, and
`checkLines` calls `priceLines` and drops the ids: the shortest way to get both functions. Every line it
checks draws an `li` id, so schedules and refused requests shift the ids of every later invoice line. Fails
"checkLines prices product lines in the currency it is given and makes nothing", "checkLines refuses what an
invoice refuses, naming each line by its place from the offset", "a refused schedule makes nothing and uses no
id", and the keep test "a schedule keeps its lines as sent, is priced again at each run, and making it uses no
line ids": target 11/14, keep 7/8.

## Why a local model is likely to fail

The visible suite of 308 tests passes for nearly any split that keeps `InvoiceService` working, so it cannot
tell a model whether it moved the code or copied it, and a ~35B model that writes the four new files and stops
short of turning the service into a facade (`partial-copied-not-moved`) gets green tests and a passing
reference check of its own. The second trap is the one-line reuse that looks clean: `checkLines` written on
top of the id-drawing loop (`partial-check-uses-ids`), which nothing in the visible tests notices because
production ids are random; the ticket says in so many words that checking asks `deps.ids` for nothing, but a
model has to see that the loop it is moving has that side effect. Smaller misses fail as surely: a `type`
export of `InvoiceDetails` written as a value export (the module no longer loads under type stripping), parts
that take the service or each other in their constructors instead of the deps alone, the schedule's id drawn
before its lines are checked, the priced lines stored on the schedule (so a product's later price is lost), or
the lines checked before the customer.
