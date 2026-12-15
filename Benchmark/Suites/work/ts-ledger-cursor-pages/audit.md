# Audit: ts-ledger-cursor-pages

Reviewed by:

No repo patch: the base lists invoices with `page` and `per_page` only. The solution adds `limit`,
opaque `cursor`s (base64url of the last invoice's `[created_at, id]`) and keyset paging after that
position in the existing `newestFirst` order; requests with `page` or `per_page` keep the old body and
get `Deprecation: true`. It updates the API reference and the changelog.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| without page parameters the list answers with data and next_cursor, 20 at a time | target | "a whole number from 1 to 100, 20 when it is left out" and "The response is `{ "data": [ … ], "next_cursor": "…" }`" and "A request with neither gets cursor pagination and no `Deprecation` header." |
| following next_cursor visits every invoice once, newest first | target | "A client gets the next page by sending the same request with `cursor` set to the `next_cursor` it was given." and "The order does not change: newest first" |
| limit takes any whole number from 1 to 100 | target | "A new query parameter, `limit`, says how many invoices to return: a whole number from 1 to 100" |
| a limit outside 1 to 100 is refused, naming limit | target | "Any other value is a `400` with the error code `invalid_parameter` and the `param` `"limit"`" |
| a cursor the API did not give out is refused | target | "A `cursor` that the API did not give out (garbled, made up, from somewhere else) is a `400` with the error code `invalid_cursor`." |
| invoices created while paging neither repeat nor shift the pages that follow | target | "Invoices created after a client fetched a page must not show up on the following pages or push other invoices along" |
| deleting invoices already seen does not make the next page skip any | target | "deleting invoices the client has already been given must not make the next page skip any" |
| status and customer filters hold on every page | target | "The `status` and `customer` filters work with cursors; clients send the same filters with every page." |
| invoices created at the same moment are paged in id order without loss | target | "among invoices created at the same moment, the larger id first" |
| next_cursor is null on the last page, even when it is full, and on an empty list | target | "`next_cursor` is `null` when there are no invoices after this page: also when the last page happens to be exactly full, and when the list is empty." |
| page and per_page still answer the old way, marked as deprecated | target | "a request that has `page` or `per_page` (or both) gets exactly the response it gets today (`data`, `page`, `per_page` and `total` …), plus the response header `Deprecation: true`. A request with neither gets cursor pagination and no `Deprecation` header." |
| page and per_page give the same pages as before | keep | "gets exactly the response it gets today (`data`, `page`, `per_page` and `total`, with the same validation)" |
| page and per_page out of range are refused as before | keep | "with the same validation" |
| an unknown status is refused | keep | "an unknown `status` is still refused" |
| filters work with page and per_page | keep | "gets exactly the response it gets today" |
| listed invoices are whole invoices | keep | "the invoices in a list are complete invoices" |
| invoices are still created and read one at a time | keep | "creating and reading single invoices work as before" |
| the invoice list needs an API key | keep | "every request still needs an API key" |
| other lists keep page and per_page | keep | "The other lists (customers, payments and so on) keep their page numbers." |

The tests only use cursors the API returned, plus values no encoding of a position would accept
("garbage", "%%%", base64 of `{"foo":1}`, "0", "null", base64 of `[]`). Header names are compared without
case. Invoices are made through the API with a manual clock a minute apart (or at one instant for the
tie test).

## solution-alt

Written independently: the keyset query lives in the repository (`InvoiceRepository.after`, which walks
the sorted matches and reports whether more remain), the cursor is the hex of `created_at|id` and is
checked for shape (an `inv_` id, a parseable UTC instant), and `limit` has its own parser in the route.
It touches `routes/invoices.ts`, `store/invoices-repo.ts` and the API reference.

## partial-offset-cursor

Has every part of the interface (limit, cursors, null at the end, filters, deprecation) but the cursor
encodes an offset, so the pages still shift when invoices are created or deleted between requests: the
insert and delete tests fail (target 9/11).

## partial-no-deprecation

The solution without the `Deprecation: true` header on page-numbered requests (target 10/11).
