**Refactor: split `InvoiceService` in three, then check a recurring schedule's lines when it is made**

`InvoiceService` in `src/invoices/service.ts` has grown into one class with three jobs: it reads invoices and works out their amounts, it makes and edits drafts, and it issues, voids, writes off and settles invoices. The code that checks and prices an invoice's lines (looking up products, checking tax rates) is a private method of it that also hands out the line ids, so nothing else can check lines without making an invoice. That is why recurring schedules are still made without their lines being checked: support keeps finding schedules with a product that is no longer sold or a tax rate that was retired, which were accepted when they were made and only fail weeks later, at their run.

Please split the service, keeping its public API and its behaviour exactly as they are, and then use the line check for schedules.

**The parts**

- `src/invoices/pricing.ts` exports two functions:
  - `checkLines(deps, lines, currency, offset = 0)` checks and prices lines as a request gives them (`NewLine`s), in `currency`, exactly as an invoice's lines are checked and priced today. A product line takes the product's name, its price in the currency and its tax rate wherever the line leaves them out. A product that does not exist, is no longer sold or has no price in the currency, a tax rate that does not exist or is no longer in use, and a line with neither a description and a unit price nor a product throw the `ValidationError` an invoice gives today, with the same message and field, naming the line by its place counted from `offset`: with an offset of 2, the second line's tax rate is `lines[3].tax_rate`. It returns one object per line, in order, with exactly the fields an invoice line stores apart from its id: `description`, `quantity`, `unit_price`, `tax_rate_id` and `product_id` (`null` when the line has no product). It writes nothing to the store and asks `deps.ids` for nothing.
  - `priceLines(deps, lines, currency, offset = 0)` returns the lines as `checkLines` gives them, each with an `id` from `deps.ids.next("li")`, in order: the lines an invoice stores.
- `src/invoices/reader.ts` exports `InvoiceReader`, with the methods `get`, `totalsFor`, `details` and `list`, and the invoice repository as `repo`. The `InvoiceDetails` type moves here.
- `src/invoices/drafts.ts` exports `InvoiceDrafts`, with `create`, `update`, `duplicate`, `addLine`, `removeLine` and `deleteDraft`. They price lines with `priceLines`.
- `src/invoices/issuing.ts` exports `InvoiceIssuing`, with `finalize`, `void`, `markUncollectible` and `settle`.

Each part is a class built from the deps alone, `new InvoiceReader(deps)`, and its methods take and return what `InvoiceService`'s methods of the same names take and return today. The parts work on their own: a draft made by an `InvoiceDrafts` and finalized by an `InvoiceIssuing`, each built from the same deps as the app, is the same invoice, with the same ids, number, dates, amounts and events, as one made and finalized through the API.

**`InvoiceService` stays** in `src/invoices/service.ts` as the one entry point that the routes, the command line and the other services use. It is still built with `new InvoiceService(deps)`, still has its fourteen methods and `repo`, and the module still exports the `InvoiceDetails` type. It holds its three parts as `reader`, `drafts` and `issuing`, and keeps no logic of its own: each of its methods calls the method of the same name on the part that does that job, with the same arguments, and gives back what that call returns.

Everything else stays exactly as it is: every endpoint and command, the ids records get, the error codes, messages and `param`s, the events and their data, and every amount. The other services and the routes may keep using `InvoiceService`.

**Then, the schedules.** `POST /v1/recurring` checks the schedule's lines with `checkLines`, in the customer's currency, after the customer is checked as today (a customer that does not exist is still a `400` on `customer`, an archived one still a `409 customer_archived`). A line that an invoice for that customer would refuse is refused the same way: a `400` with the same error body (`invalid_parameter`, the same message and the same `param`) that `POST /v1/invoices` gives for the same customer and lines. A refused schedule is not made and uses no id. A schedule that is accepted keeps its lines as they were sent, so a product's price is still looked up at each run, and making it uses no line ids.

Document the change to `POST /v1/recurring` in the API reference and note it in the changelog. Run the tests with `npm test`; they must stay green.
