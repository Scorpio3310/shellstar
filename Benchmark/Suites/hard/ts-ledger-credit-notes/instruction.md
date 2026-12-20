**Void a credit note that was issued by mistake**

Accounts sometimes issue a credit note against the wrong invoice, or for the wrong amount. Today the only way out is another invoice to cancel it, which confuses the customer and the books. We want to void a credit note, as we can void an invoice.

- `POST /v1/credit_notes/:id/void` voids an issued credit note and answers `200` with the credit note. Every credit note the API returns now has a `status`, `"issued"` or `"void"`, and `voided_at`: when it was voided (by the service's clock, like `created_at`), `null` while it is issued. A void credit note keeps its number and is still listed by `GET /v1/credit_notes`, with or without `invoice`.
- Voiding a credit note that is already void is refused with `409` and the code `invalid_state`, and changes nothing. An unknown id is a `404`.
- A void credit note credits nothing: the invoice's `amount_credited` and `amount_due` leave it out wherever the API shows them (the invoice, the invoice list, the invoices export), and so does the limit on what a new credit note may credit.
- An invoice that the voided note had paid in full is owed again: it goes back to `open`, or to `uncollectible`, keeping the date it was marked, if it had been marked uncollectible, with `paid_at` back to `null`, and it counts in the customer's balance again.
- Voiding records the event `credit_note.voided` (its subject is the credit note), with the same data as `credit_note.issued`. `GET /v1/events?type=credit_note.voided` finds it, and webhook endpoints can subscribe to it.
- A customer's statement leaves void credit notes out, as it leaves void invoices out.
- Reports treat a void credit note as they treat a void invoice. Reports over a period (credit notes, credits by reason, collections by month) leave void credit notes out, whenever they were voided. Reports as of a day still count a credit note that was voided after that day, and leave out one voided on or before it.
- Everything else about credit notes stays as it is, and the API docs and the changelog describe the change.

Run the tests with `npm test`.
