# Working on shortlink

shortlink is a URL shortener in Go: an HTTP API with API keys, redirects, expiring links and a sweeper
that removes expired ones, over a memory or JSON-file store. Read `docs/api.md` for what the API promises
and `docs/config.md` for the settings.

## Running the tests

```
go test ./...
```

It takes a few seconds. To run one package or test: `go test ./internal/server -run TestBulk`. There is
nothing to install and no build step: the module has no dependencies outside the standard library, and the
tests never use the network (they call `Server.ServeHTTP` with `httptest.NewRecorder`; nothing listens on a
port). Keep the whole suite passing, and `go vet ./...` clean.

The module says `go 1.22`: use nothing newer than Go 1.22's standard library (no range-over-func iterators,
no `testing/synctest`, no `t.Context()`).

## Layout

```
cmd/shortlink/       main: flags, config, store, clock, the server, the sweeper, shutdown;
                     transfer.go: the export and import commands
internal/
  clock/             Clock (Now, NewTicker): Real for the service, Fake for the tests
  config/            the INI config file: Parse, Load, Default; errors name the file and line
  csvio/             links as CSV, for export and import
  links/             Link, codes, target URLs, expiry rules (Expiry.Resolve), durations
  logx/              a small leveled logger: "<time> LEVEL message key=value ..."
  server/            the HTTP API and redirects: one file per concern, New(cfg, store, clock, log)
  store/             Store; Memory, and File (a Memory written to a JSON file, which reads 1.0's too)
  sweeper/           removes expired links on a ticker
  version/           the version string
docs/                api.md, config.md, operations.md
```

## Conventions

- Time comes from the injected `clock.Clock`, never `time.Now()` outside `clock.Real`, so that tests can
  fix it (`clock.NewFake`) and so that times are in the service's time zone (`[server] timezone`). The
  real clock is built in that zone; dates in requests are days there.
- Times leave the service as RFC 3339 in the service's time zone (`Server.format`).
- Handlers return errors to `fail`, which turns the store's and `links`' errors into statuses; an
  `apiError` says the status and code itself. Error bodies are `{"error": code, "message": text}`.
- The store hands out copies: changing a `links.Link` you got from it changes nothing until `Update`.
- Lists are newest first; expired links leave oldest expiry first (`links.ExpiresFirst`).
- A change to the API is a change to `docs/api.md` too, and a change to the config to `docs/config.md`
  and `shortlink.conf.example`. Add a line to `CHANGELOG.md` under the next version.
- Write the test first when fixing a bug. Tests go through `ServeHTTP` for what a client sees, and call
  packages directly for the rest.
