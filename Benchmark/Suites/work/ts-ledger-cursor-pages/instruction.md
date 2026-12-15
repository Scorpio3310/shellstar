**Cursor pagination for the invoice list**

Integrations that sync our invoices page through `GET /v1/invoices` with `page` and `per_page`. When invoices are created or deleted while they page, the pages shift under them: some invoices come back twice and others are never seen. Please move the invoice list to cursor pagination.

- A new query parameter, `limit`, says how many invoices to return: a whole number from 1 to 100, 20 when it is left out. Any other value is a `400` with the error code `invalid_parameter` and the `param` `"limit"`, the same way `per_page` is refused today.
- The response is `{ "data": [ … ], "next_cursor": "…" }`. A client gets the next page by sending the same request with `cursor` set to the `next_cursor` it was given. `next_cursor` is `null` when there are no invoices after this page: also when the last page happens to be exactly full, and when the list is empty.
- Cursors are opaque strings that clients must not build or take apart. A `cursor` that the API did not give out (garbled, made up, from somewhere else) is a `400` with the error code `invalid_cursor`.
- The order does not change: newest first, and among invoices created at the same moment, the larger id first.
- Paging must be stable. Invoices created after a client fetched a page must not show up on the following pages or push other invoices along, and deleting invoices the client has already been given must not make the next page skip any.
- The `status` and `customer` filters work with cursors; clients send the same filters with every page.
- Old clients keep working: a request that has `page` or `per_page` (or both) gets exactly the response it gets today (`data`, `page`, `per_page` and `total`, with the same validation), plus the response header `Deprecation: true`. A request with neither gets cursor pagination and no `Deprecation` header. Nothing else about the invoice API changes: an unknown `status` is still refused, the invoices in a list are complete invoices, creating and reading single invoices work as before, and every request still needs an API key. The other lists (customers, payments and so on) keep their page numbers.
- Update the API reference in the docs to describe the new parameters, the response and the deprecation.

Run the tests with `npm test`.
