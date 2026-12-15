# Operations

## Running

```
go build -o shortlink ./cmd/shortlink
./shortlink -config /etc/shortlink/shortlink.conf
```

The service logs to standard error and stops cleanly on `SIGINT` or `SIGTERM`: it finishes the requests in
flight (for up to 10 seconds), stops the sweeper, and writes the data file one last time. Run it under a
supervisor (systemd, launchd, a container runtime) that restarts it.

Put it behind a proxy that terminates TLS, and set `[server] base_url` to the public address, so that
`short_url` is right and links to the service itself are refused.

## The log

One line per event, in the service's time zone:

```
2026-03-14T10:00:00-05:00 INFO listening addr=:8080 version=1.6.0 links=1234 timezone=America/Chicago
2026-03-14T10:02:13-05:00 INFO link created code=hX7kq2m owner=marketing expires=2026-04-30 expires_at=2026-05-01T00:00:00-05:00
2026-03-14T10:05:00-05:00 INFO sweep removed=2 codes=a8Kd3pq,Zt4mW9x
2026-05-01T00:00:12-05:00 INFO visit code=hX7kq2m status=410 reason=expired
2026-05-01T00:01:00-05:00 INFO sweep removed=1 codes=hX7kq2m
2026-05-01T00:03:40-05:00 INFO visit code=hX7kq2m status=404
```

- `link created` gives the day a link was asked to expire (`expires`) and when it will (`expires_at`).
- `sweep` lines say what each pass removed; passes that remove nothing are not logged.
- `visit` lines are logged for refused visits (404, 410); successful redirects only at `debug`.
- `[log] level = debug` adds a line per request with its status and duration.

## The data file

`[store] path` is a JSON file:

```
{"version": 1, "saved": "2026-03-14T10:05:00-05:00", "links": [ ... ]}
```

It is written to a temporary file next to it and renamed, so it is never half written. Links are written
when they change; clicks every `[store] flush_interval`, so a crash loses at most that many seconds of
clicks. The service refuses to start on a file it cannot read, rather than starting empty and writing over it.

To back it up, copy it: the rename makes every copy a whole file. To restore, stop the service, put the
copy in place and start it.

## Export and import

```
shortlink -config shortlink.conf export > links.csv                 every link
shortlink -config shortlink.conf export -owner marketing -out m.csv one key's
shortlink -config shortlink.conf import -owner marketing links.csv
```

The CSV has a header row: `code,url,owner,created_at,expires_at,clicks,last_click_at,disabled,note`, times in
RFC 3339 in the service's time zone. An import needs `code` and `url` and takes the other columns when they are
there, in any order; rows without an owner get `-owner`'s. Each row is checked as the API checks a new link (the
code, the URL), and an import takes every row or none: a bad row or a code that is taken is reported with its
line, and nothing changes. `-dry-run` checks the file and says how many links it would add.

Stop the service before an import and start it after: a running service does not see changes to its data
file, and its next save would write over them. An export can run beside it; it reads the file as last saved.

## Data files from 1.0

1.0's data file had no version: `{"links": {"<code>": {"target": ..., "owner": ..., "created": ..., "hits": ...}}}`.
Later versions read it as it is and write it in the current format at their first save.

## Expired links

A link stops redirecting at its expiry (410), whatever the sweeper does. The sweeper then removes it within
`[sweeper] interval`, oldest expiry first and at most `[sweeper] batch` a pass; once it is removed, its code
answers 404 and can be used again. With a large backlog (after the service was stopped for a while), the
first passes remove `batch` links each until it is cleared.

## Time zones

`[server] timezone` decides which midnight ends a day given as `expires`, and how times are written. The
machine's own time zone does not matter: the service reads the clock in the configured zone. Changing the
setting does not move links that already exist: their `expires_at` was fixed when they were made.

## Upgrading

Stop the service, replace the binary, start it. Data files from every 1.x version are read as they are.
Read `CHANGELOG.md` for what changed.
