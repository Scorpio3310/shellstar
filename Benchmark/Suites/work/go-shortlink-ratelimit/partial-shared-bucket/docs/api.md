# API

Every `/api/` route needs an API key from the config's `[keys]`, in `X-API-Key: <secret>` or
`Authorization: Bearer <secret>`. A key sees and changes only the links it made: another key's link is
`404`, as if it did not exist. Request and response bodies are JSON (`Content-Type: application/json`);
a request body may not be over 64 KiB, and unknown fields in it are refused.

Times are RFC 3339 in the service's time zone (`[server] timezone`), like `2026-03-14T10:00:00-05:00`.

## Rate limits

When the config limits a key (`[ratelimit]`, see `docs/config.md`), every answer to a request with that key
says where it stands:

- `X-RateLimit-Limit`: the key's burst, the most requests it can make at once;
- `X-RateLimit-Remaining`: how many more it can make now, in whole requests.

A request over the limit is answered `429` with `{"error": "rate_limited", ...}`, `X-RateLimit-Remaining: 0` and
`Retry-After`: the seconds until the key can make a request again, rounded up, at least 1. It does nothing and
does not count. Requests without a good key (401), redirects and `/healthz` are not limited and carry none of
these headers, and neither do requests from keys without a limit.

## Errors

Every error is a JSON object with a code for programs and a message for people:

```
{"error": "invalid_url", "message": "invalid url: only http and https links, not \"ftp\""}
```

| Status | `error` | When |
| --- | --- | --- |
| 400 | `invalid_request` | The body is not the JSON expected, a field is unknown, a query parameter is out of range. |
| 400 | `invalid_url` | The target is not an absolute http or https URL, carries a user name or password, points at the service itself, or is too long. |
| 400 | `invalid_code` | A chosen code is not 3 to 32 letters, digits, `-` and `_`, or is reserved (`api`, `healthz`, `admin`, `static`, `login`, `logout`). |
| 400 | `invalid_expiry` | The expiry cannot be read, is not in the future, is past `max_ttl`, or more than one of `expires_at`, `expires` and `ttl` is given. |
| 401 | `unauthorized` | No API key, or an unknown one. |
| 404 | `not_found` | No such link (or not yours). |
| 409 | `code_taken` | A chosen code is in use. |
| 410 | `gone` | A redirect to a link that is disabled or has expired. |
| 413 | `too_large` | The body is over 64 KiB. |
| 415 | `unsupported_media_type` | The body is not `application/json`. |
| 429 | `rate_limited` | The key has used up its rate limit for now; `Retry-After` says when to try again. |
| 500 | `internal` | A bug; the log has the details. |

## Links

A link as the API returns it:

```
{
  "code": "hX7kq2m",
  "url": "https://shop.example.com/spring",
  "short_url": "https://sho.rt/hX7kq2m",
  "created_at": "2026-03-14T10:00:00-05:00",
  "expires_at": "2026-05-01T00:00:00-05:00",
  "clicks": 12,
  "last_click_at": "2026-03-15T08:12:40-05:00",
  "disabled": false,
  "note": "spring posters"
}
```

`expires_at` and `last_click_at` are `null` when there is none; `note` is left out when empty.

### POST /api/links

Makes a link. `201 Created` with the link, and `Location: /api/links/{code}`.

| Field | | |
| --- | --- | --- |
| `url` | required | The target: an absolute http or https URL. It is stored normalized: scheme and host in lower case, no default port, `/` for an empty path. |
| `code` | | A code of your own; otherwise one is generated (`[links] code_length` characters). Codes are case-sensitive. |
| `expires_at` | | An instant, RFC 3339. |
| `expires` | | A day, `YYYY-MM-DD`: the link works through the end of that day in the service's time zone, and stops at the midnight that ends it. |
| `ttl` | | A time to live from now: `90m`, `36h`, `7d`. |
| `note` | | Up to 500 characters, for people. |

At most one of `expires_at`, `expires` and `ttl`. With none, the link expires after `[links] default_ttl`,
or never if there is none. The expiry must be in the future and no further ahead than `[links] max_ttl`.

### POST /api/links/bulk

Makes up to 100 links: `{"links": [ ... ]}`, each item as `POST /api/links` takes it. The items are made in
order, and one that fails does not stop the rest. `200 OK` with a result per item:

```
{"created": 1, "failed": 1, "results": [
  {"index": 0, "link": { ... }},
  {"index": 1, "error": "code_taken", "message": "that code is taken"}
]}
```

An empty list, more than 100 items or a body that is not this shape is a `400` and makes nothing.

### GET /api/links

The key's links, newest first: `{"links": [...], "total": 42, "limit": 20, "offset": 0}`. `limit` (1 to
100, default 20) and `offset` (default 0) page through them.

### GET /api/links/{code}

One link.

### PATCH /api/links/{code}

Changes `url`, `note` or `disabled`; fields left out stay as they are. Answers with the link. A disabled
link answers `410` to visitors until it is enabled again.

### DELETE /api/links/{code}

Deletes the link: `204 No Content`. Its code can be used again.

### GET /api/links/{code}/stats

`{"code": "hX7kq2m", "clicks": 12, "last_click_at": "2026-03-15T08:12:40-05:00"}`.

## Redirects

`GET /{code}` answers `302 Found` with `Location:` the target and `Cache-Control: private, max-age=90`, and
counts the visit. `HEAD` answers the same and is not counted. An unknown code is `404`; a disabled link,
or one whose expiry has come, is `410`, whether or not the sweeper has removed it yet. No API key is needed.

## Health

`GET /healthz`: `{"status": "ok", "version": "1.6.0", "links": 1234, "time": "2026-03-14T10:00:00-05:00"}`.
No API key is needed.
