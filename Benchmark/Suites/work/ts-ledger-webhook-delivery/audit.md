# Audit: ts-ledger-webhook-delivery

Reviewed by: independent review, 2026-12-16. Checked each test against the ticket and ran five more fixes of cause 1 (polling for an endpoint on a timer, per store and per process; a `sending` status; a lease on `next_attempt_at`; a run that looks again after its queue), which now all pass: `finish()` and the clean-up after each test give a run that waits on a timer of its own real time, and the slow-endpoint keep test checks the open request rather than the delivery's status. The instruction now says a 410 fails the endpoint's other pending deliveries then and there, as the 410 test checks.

The base is ledger with the Full layer (`ledger-full`, 4.2.1, some 16,500 lines of TypeScript), whose webhook
dispatcher sends due deliveries one at a time from `ledger webhooks deliver`; the reports' subscriptions have a
`deliverDue` of their own. `repo.patch` makes it 4.2.2, a rework of webhook delivery that its CHANGELOG and
`docs/api.md` describe as features: `ledger serve` starts a run every `webhook_interval_seconds` (a new setting, 15 by default) whether or
not the last has finished; within a run, endpoints are sent to in parallel, each one at a time; a `Sender` answers
with `SendResult` (`status` and `headers`, the names in lower case, as `fetchSender` gives them with
`Object.fromEntries(response.headers)`); `retryAt` in `src/webhooks/retry.ts` honours `Retry-After` on a 429 or 503;
and `endpointGone` in `src/webhooks/service.ts` disables an endpoint that answered 410 and fails its pending
deliveries. The patch also rewrites `test/webhooks/delivery.test.ts` for the new `Sender` (the schedule test now
stops after the second try, and the redeliver test fails with 500 instead of 410), adds unit tests of
`retryAfterMs` and a test that a slow endpoint does not hold up another, and bumps the version. The visible suite
passes on the repo. Three causes are in it, in different places:

1. **Overlapping runs** (`deliverDue`/`deliverQueue` in `src/webhooks/dispatcher.ts`). A run takes its list of due
   deliveries at its start, and leaves alone only the deliveries that another run has in flight at the moment it
   reaches them (a per-store set of delivery ids). It never reads a delivery again: when run B starts while run A
   waits on an endpoint's first delivery, B sends that endpoint's second delivery beside it (two requests open
   at once, out of order), and when A's answer comes, A sends the second delivery again from its stale list.
   The check happens when the list is taken, the claim after an `await`.
2. **Retry timing** (`retryAt` in `src/webhooks/retry.ts`). It gives up when `attempts >= RETRY_MINUTES.length`
   (7) instead of after the eighth try, so the last retry, a day later, is lost and a delivery fails after
   20 h 36 min instead of 44 h 36 min: an outage of 21.5 hours loses the events of its first hour. And it reads
   `answer.headers["Retry-After"]`, while the names in a `SendResult` are lower case: `Retry-After` is never seen.
3. **410 Gone** (`record` and `deliverQueue` in `src/webhooks/dispatcher.ts`). `endpointGone` is called only when
   the delivery has `failed`, which a 410 reaches only once the schedule runs out, so a 410 is retried like any
   failure. And a run reads the endpoint once per queue, so after a 410, or a `PATCH active: false`, it still
   sends the rest of that endpoint's queue.

The reference takes an endpoint for the whole of a run's queue (a per-store set of endpoint ids, checked and
taken with no `await` between, so another run skips that endpoint and sends to the rest), reads each delivery
and the endpoint again before sending, makes a 410 final in `record`, gives up only when `nextAttemptAfter`
does, and finds `retry-after` whatever the case of its name.

The tests drive everything by hand: a manual clock, data made through the API (`POST /v1/customers` makes one
`customer.created` event, so one delivery to each endpoint), and runs started with the exported `deliverDue`
and a fake sender. The fake answers each URL by a plan; "hold" keeps a request open until the test answers it.
`settle()` lets the event loop turn ten times (`setImmediate`), waits a millisecond of real time, and turns it ten
times more, so every promise that can move has moved; nothing goes to the network. The fake logs every request
and the most requests open at once per URL. Its answers have lower-case header names, as `fetchSender` gives
them. `finish()` answers held requests oldest first until the runs end; when no request is held and the runs
have not ended, it gives them up to two seconds of real time before it calls them stuck, so that a fix whose run
waits for its turn at an endpoint on a timer of its own (checking again every so many milliseconds) passes like
one that waits on a promise. After each test, pass or fail, whatever is still held is answered and a run still
going is given up to two seconds, so that a run left behind cannot spill into the next test (a module-level flag
would otherwise poison every test after the first failure). The tests never look at a delivery while it is being
sent, beyond its id, so a fix that marks it in the store while it is out (another status, or a later
`next_attempt_at` as a lease) passes too.

Instruction sentences quoted below:

- S1: "Runs may overlap, and that must never send a delivery twice."
- S2: "Each endpoint gets one request from us at a time, and its due deliveries are sent oldest first, whether runs overlap or not."
- S3: "A slow endpoint holds up no other. Within a run, endpoints are sent to in parallel; and a run that starts while an earlier run is still waiting on an endpoint sends what is due to the other endpoints straight away."
- S4: "A failed try (no answer, or any answer but a 2xx) is retried 1 minute after it; each further failed try is retried 5 minutes, 30 minutes, 2 hours, 6 hours, 12 hours and 24 hours after it, in that order: eight tries in all. A delivery is never tried before its time. When the eighth try fails, the delivery has failed. A delivery that has failed has no next attempt and is not tried again."
- S5: "A `429` or `503` answer may carry `Retry-After`, as a number of seconds or as an HTTP date. The next try is then at the later of the time the schedule gives and the time `Retry-After` asks for, but never more than 24 hours after the failed try."
- S6: "A `Retry-After` that can't be read, or that comes with any other answer, changes nothing."
- S7: "Waiting longer doesn't give a delivery more tries: it still has eight."
- S8: "`410 Gone` means the endpoint is gone for good. That delivery fails at once, without retries; the endpoint is disabled (`active: false`); its other pending deliveries, also those waiting for a retry, fail then and there, without being sent; and nothing more is sent to it, not even what is due in the same run."
- S9: "Events that happen while it is disabled are not sent to it. Once someone turns it back on (`PATCH` with `active: true`), it gets the events that happen from then on. Other endpoints carry on as before."
- S10: "In the same way, an endpoint that is disabled through the API gets nothing more, also from a run that is already under way."
- S11: "Nothing else changes: the requests, their headers and signature, which events go to which endpoints, how each try is recorded, that disabled and deleted endpoints get nothing, sending a delivery again by hand, and the API."
- S12: the partner's report: "Some events reach us twice, with the same `Ledger-Delivery` id. It happens on busy days, when our archive endpoint … is slow to answer." and "the events from the first hour of the outage never reached us at all".

| Hidden test | Group | Requirement |
| --- | --- | --- |
| an event is sent once when a second run starts while the first is still sending to its endpoint | target | S1, S12 (two deliveries to one endpoint; run B starts while A holds the first; each sent once, oldest first, `attempts` 1) |
| overlapping runs send to an endpoint one request at a time, oldest first | target | S2 (three deliveries, every request held; a fourth event and run B while the first is open: nothing more goes out; never two open at once; all four in order) |
| three overlapping runs over two endpoints send every delivery once | target | S1, S2 (archive and main, runs started as new events come; each delivery once, archive's in order) |
| a delivery that keeps failing is tried eight times on the schedule, then given up | target | S4 (each `next_attempt_at`; a run a minute early sends nothing; after the eighth try `failed` with `next_attempt_at` null, and nothing after) |
| an endpoint that was down for 21 hours still gets the events from the start of the outage | target | S4, S12 (a run every five minutes for two days; 503 until 21 h 30 min; delivered on the eighth try) |
| a 503 with Retry-After in seconds is not tried again before then | target | S5 (`retry-after: 3600`: next try an hour later; runs at 1, 6 and 59 minutes send nothing) |
| a 429 with Retry-After as an HTTP date is not tried again before that time | target | S5 (an IMF-fixdate 1 h 50 min ahead; nothing a second before it) |
| Retry-After never makes a delivery wait more than 24 hours | target | S5 (200000 seconds, and a date three days ahead: both 24 hours) |
| waiting for Retry-After does not give a delivery more tries | target | S5, S7 (`retry-after: 7200` every time: waits of 2 h, 2 h, 2 h, 2 h, 6 h, 12 h, 24 h, then `failed` after eight tries) |
| an endpoint that answers 410 is disabled and that delivery fails at once | target | S8, S9 ("Other endpoints carry on": the other endpoint stays active; nothing more to the old one three days later) |
| after a 410 the endpoint's other pending deliveries fail without being sent, also those due in the same run | target | S4 (no next attempt), S8 (one delivery waiting for its retry, three due in the run; the second request answers 410; the rest fail with 0 attempts) |
| an endpoint disabled while a run is under way gets nothing more from that run | target | S10 (`PATCH active: false` while the first of three requests is open) |
| after a 410 the endpoint gets nothing until it is turned back on, then gets new events | target | S8, S9 (an event while disabled is not sent; after `active: true` a new one is; the 410 delivery stays failed) |
| deliveries are signed and go to the endpoints that want them | keep | S11 ("the requests, their headers and signature, which events go to which endpoints, how each try is recorded") |
| within one run a slow endpoint does not hold up another | keep | S3 ("Within a run, endpoints are sent to in parallel") |
| a run that starts while another waits on a slow endpoint sends what is due to the other endpoints | keep | S3 ("a run that starts while an earlier run is still waiting on an endpoint sends what is due to the other endpoints straight away") |
| an endpoint's deliveries in one run go one at a time, oldest first | keep | S2 ("whether runs overlap or not") |
| a failed try is retried a minute later, then five minutes later | keep | S4 (no answer, and a 404) |
| a Retry-After that is shorter than the schedule, can't be read, or comes with another answer changes nothing | keep | S5 ("the later of"), S6 (`30` on a 503, `soon` on a 503, `3600` on a 500, a past date on a 429: all a minute) |
| deliveries to disabled and deleted endpoints are not sent | keep | S11 ("that disabled and deleted endpoints get nothing") |
| a delivery can be sent again by hand | keep | S11 ("sending a delivery again by hand") |
| a 410 from one endpoint leaves the other endpoints alone | keep | S9 ("Other endpoints carry on as before.") |

The keep tests pass on the repo: its runs are parallel per endpoint, its first retries are right, and it ignores
every `Retry-After`, so the keep test of `Retry-After` that changes nothing passes too; that test guards against a
fix that honours it on other answers, unread values or short waits. The three keep tests of overlapping and slow
endpoints are what an over-cautious fix for cause 1 breaks.

## solution-alt

Written apart, and differently in each place. Each endpoint has a line per store (a map of promises): a run
joins the end of the line of each endpoint it has due deliveries for, and when its turn comes sends that
endpoint's due deliveries one at a time, looking the next one up afresh in the store each time (so what another
run sent, or what a 410 failed, is never sent). A run that finds an endpoint busy waits in that endpoint's line
instead of skipping it, while its other endpoints go at once. The answer's header names are lower-cased in the
dispatcher as it comes in, and `retryAt` gives up at `attempts >= MAX_ATTEMPTS` and returns null for a 410, which
lets the repo's own `endpointGone` call fire. It touches `src/webhooks/dispatcher.ts` and `src/webhooks/retry.ts`.

## partial-busy-flag

The reference for causes 2 and 3, but cause 1 "fixed" the obvious way: a module-level `running` flag, and a run
that starts while another is going returns at once. No delivery is sent twice and every target test passes,
but a run that starts while another waits on a slow endpoint sends nothing, so "a run that starts while another
waits on a slow endpoint sends what is due to the other endpoints" fails (target 13/13, keep 8/9).

## partial-retry-after-missed

The reference, except that `retryAt` still reads `answer.headers["Retry-After"]`: the agent fixed the duplicates,
the give-up boundary and the 410, and took the `Retry-After` code for working (a test of its own with a
capitalised header in the fake passes). The four `Retry-After` target tests fail (target 9/13, keep 9/9).

## Other half fixes checked

Each was run against the tests and fails, without being kept as a partial:

- A delivery read again before it is sent, with the repo's in-flight set, but no claim on the endpoint: no
  duplicates, but run B sends an endpoint's second delivery while A's first is open: "overlapping runs send to
  an endpoint one request at a time, oldest first" fails (target 12/13).
- Runs chained one after another (a module-level promise): the busy flag's keep test fails (keep 8/9).
- Endpoints one after another within a run: "within one run a slow endpoint does not hold up another" fails
  (keep 8/9).
- 410 made final, but the queue still sends from its list and its endpoint as read at its start: the same-run
  410 test and the disabled-mid-run test fail (target 11/13).
- The give-up boundary left as it is: the schedule, outage and `Retry-After` tries tests fail (target 10/13).
- A 410 that fails only its own delivery, without disabling the endpoint: three of the 410 tests fail
  (target 10/13).
- A 410 that disables the endpoint and leaves its other deliveries to fail as each comes due: the delivery
  waiting for its retry is still pending after the run, which the instruction says fails "then and there"
  (target 12/13).

## Other valid designs checked

Each was made from the reference by changing how cause 1 is fixed, and passes every test (22/22): a run that
finds an endpoint taken waits for it by checking again every 20 ms, or every 250 ms with one set of endpoints
for the whole process instead of one per store; a delivery marked `sending` in the store while it is out; a
delivery whose `next_attempt_at` is pushed 15 minutes ahead while it is out, as a lease; and a run that, having
sent its endpoint's queue, looks again for what has come due there meanwhile. With solution-alt, which waits in
the endpoint's line, and the reference, which leaves the endpoint to a later run, that covers waiting, skipping,
claiming in the store and polling.
