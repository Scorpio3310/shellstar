# shortlink

A small URL shortener for a team: API keys make links, anyone with a link is redirected. Links can expire
at a time, at the end of a day or after a while, and a sweeper removes the expired ones. One binary, one
config file, one JSON data file, and nothing outside Go's standard library.

## Running it

Go 1.22 or later.

```
cp shortlink.conf.example shortlink.conf     # then set base_url, timezone and the [keys]
go run ./cmd/shortlink -config shortlink.conf
```

```
curl -s localhost:8080/api/links -H 'X-API-Key: mk_0123456789abcdef' \
  -H 'Content-Type: application/json' \
  -d '{"url": "https://shop.example.com/spring", "expires": "2026-04-30", "note": "spring posters"}'
```

```
{"code":"hX7kq2m","url":"https://shop.example.com/spring","short_url":"https://sho.rt/hX7kq2m",
 "created_at":"2026-03-14T10:00:00-05:00","expires_at":"2026-05-01T00:00:00-05:00","clicks":0,
 "last_click_at":null,"disabled":false,"note":"spring posters"}
```

`https://sho.rt/hX7kq2m` now redirects to the shop until the end of 30 April in the service's time zone.

`shortlink -config shortlink.conf -check` reads the config and says whether it is valid; `shortlink -version`
prints the version.

## What it does

- `POST /api/links` makes a link with a generated code (7 characters by default) or one you choose;
  `POST /api/links/bulk` makes up to 100 at once.
- `GET /{code}` redirects (302) and counts the visit. Unknown codes are 404, disabled or expired links 410.
- Links can be listed, read, changed (target, note, disabled), deleted, and their clicks read, by the key
  that made them. Other keys' links are invisible.
- An expiry is an instant (`expires_at`), a day (`expires`: the link works through the end of that day
  in the service's time zone) or a time to live (`ttl`: `72h`, `7d`). `[links] default_ttl` and
  `max_ttl` set a default and a limit.
- The sweeper removes expired links every minute, oldest expiry first, at most `[sweeper] batch` a pass.
- Links are kept in a JSON file (`[store] path`), written on every change and every 10 seconds for clicks.
- API keys can be rate limited (`[ratelimit]`): a token bucket per key, with `429` and `Retry-After` when a
  key is over its limit.

[docs/api.md](docs/api.md) is the API, [docs/config.md](docs/config.md) every setting, and
[docs/operations.md](docs/operations.md) running it: logs, the data file, backups, upgrades.

## Command line

```
shortlink -config shortlink.conf                                   serve
shortlink -config shortlink.conf -check                            check the config
shortlink -config shortlink.conf export -owner marketing > links.csv
shortlink -config shortlink.conf import -owner marketing -dry-run links.csv
shortlink -version
```

`export` and `import` work on the data file as CSV: a spreadsheet of codes and URLs imports as it is. An
import takes every row or none. Stop the service before importing.

## Developing

```
go test ./...
go vet ./...
```

The tests run in a couple of seconds and never touch the network. See [AGENTS.md](AGENTS.md) for the layout
and conventions.
