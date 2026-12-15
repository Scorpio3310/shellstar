# Audit: go-shortlink-flaky

Reviewed by: independent review, 2026-12-15. Checked each test against the ticket and, in the VM, that the visible test fails 103 runs in 400 on the repo and none on the solution, that under `go test -count=50` each of the four order tests fails 50 times in 50 with the order bug left in, that the repo and both partials score as stated on 10 runs of 10, and that the solution and solution-alt pass 50 times in 50 with no flake; no change.

The repo is the shortlink base at 1.6.1 (`repo.patch`), with two changes that its CHANGELOG describes as harmless:

- `store.Memory.Expired` stops scanning the map once it has `limit` expired links and sorts only those. Go's maps
  iterate from a random point, so a pass takes any `limit` expired links, not the ones that expired first. With the
  visible test's three links and a batch of two, the scan finds the oldest two first in 6 of the 8 starting slots:
  `TestSweeperExpiresOldest` fails about one run in four. The file store embeds the memory store, so it has the
  same bug.
- `Server.makeLink` (shared by `POST /api/links` and `POST /api/links/bulk`) takes `time.Now()` instead of the
  injected clock. `Expiry.Resolve` reads an `expires` day in the location of the time it is given, so on a UTC host
  a Chicago service's day ends at 18:00 local; with the fake clock in the tests, every expiry is reckoned from the
  real date, months after the clock's, so dates in the clock's future are refused as past and TTLs land far away.

The reference solution sorts all expired links before cutting to `limit`, and takes `s.clock.Now()` (still to the
second). `solution-alt` keeps the `limit` earliest in a bounded heap while scanning (so a backlog is never copied
whole) and reads the time through a `Server.now()` helper. `partial-order-only` fixes only the store,
`partial-clock-only` only the server: each leaves one half of the target tests red.

The order tests play each case 50 times (20 over the file store) on fresh stores, with links inserted in shuffled
orders; under the bug each round passes with a probability of at most about 1/4, so a buggy store passes a whole
test with a probability below 1e-12. The clock tests use a fake clock in March 2026 and zones other than the
VM's (Chicago, Kolkata, Ljubljana).

Instruction sentences quoted below:

- S1: "`go test ./...` fails about one run in four, always on the same test, and passes again when it is rerun"
- S2: "A sweeper pass removes the links that expired first (ties go by creation time, then by code), whatever the batch size and however many expired links are waiting, on every run, not on most runs."
- S3: "An `expires` day ends at the midnight that ends that day in the service's time zone, whatever zone the host is in."
- S4: "Every time the service records or checks for a link (its `created_at`, and its expiry from `expires`, `expires_at`, `ttl` or `default_ttl`, whether it is made alone or in bulk) comes from the service's clock, as AGENTS.md says; nothing reads the host's clock directly."
- S5: "The API, its error answers and the log lines stay as they are."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `TestSweepRemovesTheOldestFirst` | target | S1, S2 (8 expired, 3 live, 1 never; batch 3; 50 shuffled rounds) |
| `TestSweepPassesDrainInExpiryOrder` | target | S2 (file store; batch 2 over 7 expired; every pass within the batch; 20 rounds) |
| `TestExpiryTiesGoByCreationThenCode` | target | S2 (ties by creation time, then code; 50 rounds) |
| `TestSweepTakesTheOldestFromABigBacklog` | target | S2 ("however many expired links are waiting": 300, batch 10) |
| `TestDateExpiryEndsAtMidnightInServiceZone` | target | S3, S4, S5 (`expires_at`, `created_at` and the `link created` log line) |
| `TestDateExpiryBoundaryOnRedirect` | target | S3, S4 (302 at 23:59:59, 410 and swept at midnight, Asia/Kolkata) |
| `TestExpiryInThePastRefused` | target | S4, S5 (past day and instants refused as `invalid_expiry`; today's day accepted) |
| `TestTTLCountsFromTheServiceClock` | target | S4 (`ttl`; boundary on redirect) |
| `TestExpiresAtIsAnInstant` | target | S4 (`expires_at`, shown in the service's zone; boundary on redirect) |
| `TestDefaultTTLFromTheServiceClock` | target | S4 (`default_ttl`) |
| `TestBulkUsesTheServiceClock` | target | S4 ("whether it is made alone or in bulk") |
| `TestCreateAnswersWithTheLink` | keep | S5 |
| `TestChosenCodeIsTakenOnce` | keep | S5 |
| `TestBadTargetsAreRefused` | keep | S5 |
| `TestRedirectCountsVisits` | keep | S5 |
| `TestUnknownCodeIs404` | keep | S5 |
| `TestDisabledLinkIsGone` | keep | S5 |
| `TestAPIKeyIsRequired` | keep | S5 |
| `TestKeysSeeOnlyTheirOwnLinks` | keep | S5 |
| `TestDeleteFreesTheCode` | keep | S5 |
| `TestSweepKeepsLinksThatStillWork` | keep | S2, S5 (a link expiring at the clock's instant goes, one a nanosecond later stays) |
