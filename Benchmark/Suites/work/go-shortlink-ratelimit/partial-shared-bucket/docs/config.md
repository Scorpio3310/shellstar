# Configuration

shortlink reads one INI file, `shortlink.conf` unless `-config` names another. `shortlink.conf.example` has
every setting with its default.

```
[section]
key = value      ; a comment
# a comment
```

- Sections and keys are lower case. Values may be in double quotes, which are taken off.
- `;` and `#` start a comment at the start of a line, or after a space; elsewhere they are part of the value.
- An unknown section or key is an error, and so is a section or a key given twice in one section.
- Every error names the file and the line: `shortlink.conf:12: code_length: must be 4 to 16, not 3`.
- Durations are written as Go writes them (`90s`, `15m`, `36h`, `1h30m`) or in whole days (`7d`).

Every setting has a default, so an empty file is valid. `shortlink -check` reads the file and stops.

## [server]

| Key | Default | |
| --- | --- | --- |
| `addr` | `:8080` | Where to listen. `-addr` on the command line wins. |
| `base_url` | `http://localhost:8080` | What short URLs start with; a trailing `/` is dropped. Links to this host are refused. |
| `timezone` | `UTC` | An IANA time zone name (`America/Chicago`). Expiry days are days here, and every time in responses and the log is written here. |
| `read_timeout` | `5s` | The longest a request may take to arrive. |
| `write_timeout` | `10s` | The longest an answer may take to leave. |

## [store]

| Key | Default | |
| --- | --- | --- |
| `path` | none | The JSON data file. Without one, links live in memory and are lost when the service stops. |
| `flush_interval` | `10s` | How often clicks are written to the file. Other changes are written at once. |

## [links]

| Key | Default | |
| --- | --- | --- |
| `code_length` | `7` | The length of generated codes, 4 to 16. |
| `max_url_length` | `2048` | The longest target accepted, 64 to 65536. |
| `default_ttl` | none | The time to live of a link made without an expiry; `none` means such links never expire. |
| `max_ttl` | none | The furthest ahead an expiry may be; `none` means no limit. `default_ttl` may not be longer. |

## [sweeper]

| Key | Default | |
| --- | --- | --- |
| `interval` | `1m` | The time between passes; `off` turns the sweeper off (expired links still answer 410). |
| `batch` | `500` | The most links one pass removes, oldest expiry first; `0` for no limit. |

## [log]

| Key | Default | |
| --- | --- | --- |
| `level` | `info` | `debug`, `info`, `warn` or `error`. `debug` logs every request. |

## [ratelimit]

How often each API key may call the API. Without the section, or with `rate = off`, keys are not limited.

| Key | Default | |
| --- | --- | --- |
| `rate` | `off` | Requests per key: `N/s`, `N/m` or `N/h`, with `N` a whole number of at least 1; or `off`. |
| `burst` | the `N` of the rate | The most requests a key can make at once, at least 1. |

Each key has a bucket of `burst` tokens, full at the start. Every API request with the key takes one, whatever
it is answered; tokens come back at `rate`, a little at a time, up to `burst`. A request that finds no whole
token is answered `429` and takes nothing. Redirects and `/healthz` are never limited, and a request without a
good key takes no token.

`[ratelimit.<name>]` sets one key's own `rate`, `burst` or both; what it leaves out comes from `[ratelimit]`,
and a burst set in neither is the `N` of the key's rate. `rate = off` there lifts the limit for that key. The
name must be a key in `[keys]`.

```
[ratelimit]
rate = 120/m           ; 2 a second, up to 120 at once
burst = 20             ; up to 20 at once

[ratelimit.importer]
rate = 1000/h          ; burst 20, from [ratelimit]
```

## [keys]

One line per API key: `name = secret`.

```
[keys]
marketing = mk_6f1c0b9e2d7a48c3
support   = sp_93a7d2e4c81f0b56
```

- The name is who owns the links the key makes: 1 to 32 lower-case letters, digits, `-` and `_`.
- The secret is at least 16 characters, without spaces, and no two keys share one.
- Renaming a key hands its links to nobody: they keep working, but no key can list or change them.
