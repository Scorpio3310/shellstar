A script on the support team's side went into a loop last week and made 40,000 links in an hour, and nothing stopped it. We want a rate limit per API key, set in the config file:

```
[ratelimit]
rate = 120/m
burst = 20

[ratelimit.importer]
rate = 1000/h
```

**Settings**

- `rate` is `N/s`, `N/m` or `N/h`, with `N` a whole number of at least 1, or `off`. Without a `[ratelimit]` section, or with `rate = off` in it, keys are not limited, except one whose own section (below) sets a rate; answers to a key that is not limited carry none of the headers below.
- `burst` is a whole number of at least 1. When it is not set, it is the `N` of the rate.
- `[ratelimit.<name>]` sets the `rate`, the `burst` or both for the key called `<name>` in `[keys]`. What it leaves out comes from `[ratelimit]`, and a burst set in neither is the `N` of that key's rate. `rate = off` there lifts the limit for that key alone.
- A bad rate or burst, an unknown setting, or a `[ratelimit.<name>]` section for a name that is not in `[keys]` is a config error that names the file and the line, like the config's other errors (`shortlink.conf:12: ...`). For an unknown key, the line is the section's.

**Behaviour:** a token bucket per key, on the service's clock.

- Each key's bucket holds up to `burst` tokens and starts full. Tokens come back continuously at the rate (at 120/m, one every half second, in fractions in between), up to `burst`.
- Every request to an `/api/` route that passes the API key check takes one token, whatever it is then answered; a bulk create is one request. Requests that fail the key check, redirects and `/healthz` are never limited and take no token.
- Answers to a limited key's requests carry `X-RateLimit-Limit` (its burst) and `X-RateLimit-Remaining` (the tokens left after this request, rounded down to a whole number).
- A request that finds less than one token is answered `429` with `{"error": "rate_limited", "message": "..."}` (the message is up to you), `X-RateLimit-Limit`, `X-RateLimit-Remaining: 0`, and `Retry-After`: the seconds until a whole token is back, rounded up to a whole second, and at least 1. It takes no token and does nothing else.

Code that builds a server from a config must get rate limiting with no other change, and the rest of the API stays as it is. Document the settings and the headers where the other settings and headers are documented.
