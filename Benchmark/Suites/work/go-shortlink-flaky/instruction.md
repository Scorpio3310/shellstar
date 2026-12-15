Two problems with shortlink since we deployed 1.6.1. They may or may not be related; I haven't dug in.

**CI is flaky.** `go test ./...` fails about one run in four, always on the same test, and passes again when it is rerun, so people have been rerunning it until it goes green. One of this morning's failures:

```
--- FAIL: TestSweeperExpiresOldest (0.00s)
    sweeper_test.go:35: first pass removed [spring-b spring-c], want [spring-a spring-b]
FAIL
FAIL	example.com/shortlink/internal/sweeper	0.004s
```

The test is right; leave it as it is.

**Links expire early in production.** Marketing made a link on 4 December to run through 11 December, and it stopped working at 6 pm on the 11th. Production runs with `timezone = America/Chicago` in `[server]`; the host's own clock is set to UTC. From the service's log:

```
2026-12-04T09:12:40-06:00 INFO link created code=hX7kq2m owner=marketing expires=2026-12-11 expires_at=2026-12-11T18:00:00-06:00
2026-12-11T18:00:12-06:00 INFO visit code=hX7kq2m status=410 reason=expired
2026-12-11T18:00:41-06:00 INFO sweep removed=1 codes=hX7kq2m
2026-12-11T18:03:12-06:00 INFO visit code=hX7kq2m status=404
```

Fix both:

- A sweeper pass removes the links that expired first (ties go by creation time, then by code), whatever the batch size and however many expired links are waiting, on every run, not on most runs.
- An `expires` day ends at the midnight that ends that day in the service's time zone, whatever zone the host is in. Every time the service records or checks for a link (its `created_at`, and its expiry from `expires`, `expires_at`, `ttl` or `default_ttl`, whether it is made alone or in bulk) comes from the service's clock, as AGENTS.md says; nothing reads the host's clock directly.

The API, its error answers and the log lines stay as they are.
