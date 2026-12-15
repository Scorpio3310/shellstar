# Audit: go-shortlink-ratelimit

Reviewed by: independent review, 2026-12-15. Checked each test against the ticket (every Remaining and Retry-After lands off a rounding edge) and wrote and ran in the VM a third solution of my own (a middleware in front of the mux with exact integer token arithmetic, its own section reader), which scores 22/22; I reworded S1, which said a key section's rate does not apply without `[ratelimit]`, against S3 and both solutions (no test reaches that case).

The repo is the shortlink base as it is: no rate limits, and `[ratelimit]` is an unknown section, so every config
the target tests use fails to parse ("unknown section [ratelimit]", on the section's line). The keep tests use a
config without `[ratelimit]`, which must keep limiting nothing.

The hidden tests build the service as the command does, `server.New(cfg, store, clock, log)` from `config.Parse`,
on a fake clock, and only read answers: status, `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `Retry-After`,
the error code. They assume no type or function of the solution. Waits are chosen off whole seconds (44.5 s,
19.75 s, 7.5 s, 0.05 s) and refills off whole tokens (2.5, 1.5), so float and integer implementations agree.

The reference solution adds `internal/ratelimit` (a float token bucket per key), `[ratelimit]` and
`[ratelimit.<name>]` parsing with `Config.Limits()`, and a check in `Server.authenticated` after the key check;
it documents the settings and headers and adds tests. `solution-alt` is written apart: GCRA (one "bucket full
again" time per key, integer durations) inside the server package, and its own section parser in the config
package. `partial-retry-after-floor` truncates Retry-After instead of rounding up. `partial-shared-bucket` keeps
one bucket for the whole service with `[ratelimit]`'s limit and ignores the key sections.

Instruction sentences quoted below:

- S1: "`rate` is `N/s`, `N/m` or `N/h`, with `N` a whole number of at least 1, or `off`. Without a `[ratelimit]` section, or with `rate = off` in it, keys are not limited, except one whose own section (below) sets a rate; answers to a key that is not limited carry none of the headers below."
- S2: "`burst` is a whole number of at least 1. When it is not set, it is the `N` of the rate."
- S3: "`[ratelimit.<name>]` sets the `rate`, the `burst` or both for the key called `<name>` in `[keys]`. What it leaves out comes from `[ratelimit]`, and a burst set in neither is the `N` of that key's rate. `rate = off` there lifts the limit for that key alone."
- S4: "A bad rate or burst, an unknown setting, or a `[ratelimit.<name>]` section for a name that is not in `[keys]` is a config error that names the file and the line, like the config's other errors (`shortlink.conf:12: ...`). For an unknown key, the line is the section's."
- S5: "Each key's bucket holds up to `burst` tokens and starts full. Tokens come back continuously at the rate (at 120/m, one every half second, in fractions in between), up to `burst`."
- S6: "Every request to an `/api/` route that passes the API key check takes one token, whatever it is then answered; a bulk create is one request. Requests that fail the key check, redirects and `/healthz` are never limited and take no token."
- S7: "Answers to a limited key's requests carry `X-RateLimit-Limit` (its burst) and `X-RateLimit-Remaining` (the tokens left after this request, rounded down to a whole number)."
- S8: "A request that finds less than one token is answered `429` with `{\"error\": \"rate_limited\", \"message\": \"...\"}` (the message is up to you), `X-RateLimit-Limit`, `X-RateLimit-Remaining: 0`, and `Retry-After`: the seconds until a whole token is back, rounded up to a whole second, and at least 1. It takes no token and does nothing else."
- S9: "Code that builds a server from a config must get rate limiting with no other change, and the rest of the API stays as it is."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `TestBurstThenTooManyRequests` | target | S5, S7, S8, S9 |
| `TestTooManyRequestsAnswer` | target | S8 (body, JSON, Retry-After 20 for 19.75 s; the refused create makes nothing) |
| `TestRetryAfterRoundsUp` | target | S8 (44.5 s is 45) |
| `TestRetryAfterIsAtLeastOneSecond` | target | S8 (50 ms is 1) |
| `TestTokensRefillByTheServiceClock` | target | S5, S7 (2.5 tokens after 1.25 s at 2/s: Remaining 1) |
| `TestRefusedRequestsTakeNoToken` | target | S8 ("It takes no token") |
| `TestBucketIsCappedAtBurst` | target | S5 ("up to `burst`") |
| `TestEachKeyHasItsOwnBucket` | target | S5 ("Each key's bucket") |
| `TestKeySectionsOverrideRateAndBurst` | target | S2, S3 (burst from the key's own rate; from `[ratelimit]`; the key's own) |
| `TestRateOffLiftsTheLimit` | target | S1, S3 (`rate = off` for one key, and for all) |
| `TestOnlyKeyedAPIRequestsAreLimited` | target | S6, S1 (no headers on redirects, `/healthz`, 401s) |
| `TestEveryAPIAnswerTakesAToken` | target | S6 (201, 200, 404, 400 and a bulk create each take one) |
| `TestRateLimitConfigErrorsNameTheLine` | target | S1, S2, S4 |
| `TestRateLimitConfigForms` | target | S1, S2, S3 (every form parses; a key section may come first or stand alone) |
| `TestWithoutRateLimitNothingIsLimited` | keep | S1 |
| `TestCreateAnswersWithTheLink` | keep | S9 |
| `TestBulkCreate` | keep | S9 |
| `TestRedirectCountsVisits` | keep | S9 |
| `TestUnknownCodeIs404` | keep | S9 |
| `TestAPIKeyIsRequired` | keep | S9 |
| `TestKeysSeeOnlyTheirOwnLinks` | keep | S9 |
| `TestConfigStillRefusesUnknownSections` | keep | S4, S9 (`[ratelimits]` is still an unknown section, on its line) |
