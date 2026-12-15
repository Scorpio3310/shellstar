# Changelog

## 1.7.0 (unreleased)

- Rate limits per API key: `[ratelimit]` `rate` and `burst`, and `[ratelimit.<name>]` for one key. Answers say
  `X-RateLimit-Limit` and `X-RateLimit-Remaining`; a request over the limit is `429` with `Retry-After`.

## 1.6.0 (2026-11-18)

- `POST /api/links/bulk` makes up to 100 links in one request, with a result per link.
- `/healthz` says the version.
- `shortlink -check` reads the config file and stops.
- Fixed: `PATCH` with an invalid `url` changed the note before refusing the request.

## 1.5.1 (2026-10-02)

- Fixed: a link that expired while the sweeper was paused redirected until the next pass; redirects now
  check the expiry themselves and answer 410.
- Fixed: the data file could be left half written when the disk filled up; it is written to a temporary
  file and renamed.

## 1.5.0 (2026-08-26)

- `[server] timezone`: expiry dates are days in the service's time zone, and every time in responses and
  the log is written in it. The default is UTC, as before.
- `expires` (a day, `YYYY-MM-DD`) beside `expires_at` and `ttl`.
- `[links] max_ttl` limits how far ahead an expiry may be.

## 1.4.0 (2026-06-30)

- The sweeper removes at most `[sweeper] batch` links a pass (500 by default), oldest expiry first, so a
  backlog does not hold the store's lock for long.
- Clicks are written to the data file every `[store] flush_interval` instead of on every visit.
- `HEAD /{code}` answers like `GET` but is not counted.

## 1.3.0 (2026-05-12)

- `shortlink export` and `shortlink import`: the data file as CSV, one owner's links or all of them. An
  import takes every row or none, and checks each as the API checks a new link.
- `GET /api/links/{code}/stats`.
- `Authorization: Bearer <secret>` beside `X-API-Key`.
- Fixed: two keys with the same secret were accepted; the config now refuses them.

## 1.2.0 (2026-03-30)

- The config file names the line of every error, and unknown settings are errors.
- `[log] level`.

## 1.1.0 (2026-02-16)

- The data file has a version. Files from 1.0 are read, and written in the new format at the next save.
- Links can expire: `expires_at` or `ttl`, and `[links] default_ttl`. A sweeper removes expired links.
- `PATCH /api/links/{code}` with `disabled`.

## 1.0.0 (2026-01-12)

- Make, list, read and delete links with API keys; redirects; a JSON data file.
