**Webhooks: events twice, events lost after an outage, and a 410 that never stops**

Northwind Logistics receives our webhooks at three endpoints. Their integration team sent us this a few days after we upgraded them to 4.2.2:

> 1. Some events reach us twice, with the same `Ledger-Delivery` id. It happens on busy days, when our archive endpoint (`https://archive.northwind.example/ledger`) is slow to answer.
> 2. Our main endpoint was down on Sunday, 13 December, from 02:10 to 23:40 UTC, and answered `503` with `Retry-After: 3600` the whole time. You tried again after one minute, then five, then thirty, as if there were no `Retry-After`. Worse, the events from the first hour of the outage never reached us at all, though your docs say you keep trying for about two days.
> 3. Since we retired `https://old.northwind.example/ledger` it has answered `410 Gone`, and you kept sending to it for most of a day: every event, each one again and again.

They run `ledger serve`, which since 4.2.2 sends the deliveries that are due itself, every 15 seconds. Each time, it starts a run, as `ledger webhooks deliver` does once; a run that is still waiting on a slow endpoint can be going when the next one starts.

What we expect:

- Runs may overlap, and that must never send a delivery twice. Each endpoint gets one request from us at a time, and its due deliveries are sent oldest first, whether runs overlap or not.
- A slow endpoint holds up no other. Within a run, endpoints are sent to in parallel; and a run that starts while an earlier run is still waiting on an endpoint sends what is due to the other endpoints straight away.
- A failed try (no answer, or any answer but a 2xx) is retried 1 minute after it; each further failed try is retried 5 minutes, 30 minutes, 2 hours, 6 hours, 12 hours and 24 hours after it, in that order: eight tries in all. A delivery is never tried before its time. When the eighth try fails, the delivery has failed. A delivery that has failed has no next attempt and is not tried again.
- A `429` or `503` answer may carry `Retry-After`, as a number of seconds or as an HTTP date. The next try is then at the later of the time the schedule gives and the time `Retry-After` asks for, but never more than 24 hours after the failed try. A `Retry-After` that can't be read, or that comes with any other answer, changes nothing. Waiting longer doesn't give a delivery more tries: it still has eight.
- `410 Gone` means the endpoint is gone for good. That delivery fails at once, without retries; the endpoint is disabled (`active: false`); its other pending deliveries, also those waiting for a retry, fail then and there, without being sent; and nothing more is sent to it, not even what is due in the same run. Events that happen while it is disabled are not sent to it. Once someone turns it back on (`PATCH` with `active: true`), it gets the events that happen from then on. Other endpoints carry on as before.
- In the same way, an endpoint that is disabled through the API gets nothing more, also from a run that is already under way.
- Nothing else changes: the requests, their headers and signature, which events go to which endpoints, how each try is recorded, that disabled and deleted endpoints get nothing, sending a delivery again by hand, and the API. Our tests and `ledger webhooks deliver` start a run with the function that sends a request, and read its answer (the status and the headers) as they do now: keep that as it is.

Run the tests with `npm test`.
