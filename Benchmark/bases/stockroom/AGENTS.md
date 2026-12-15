# Working on stockroom

stockroom is an inventory CLI and library: `python3 -m stockroom` (the program calls itself `stock`). Python 3.9
or later, standard library only, SQLite for storage. [README.md](README.md) says what it does; this file says
how the code is put together.

## Tests

```
python3 -m unittest
```

from the repository root. The suite runs in a few seconds and must stay green. Tests make their databases
under the system temporary folder and freeze the clock at 2026-03-14 12:00 UTC (`tests/helpers.py`), so
outputs are stable. Most command tests compare the whole output; when a change alters output on purpose,
update the expected text in the test, do not loosen the assertion.

## Layout

```
stockroom/
  cli/        argparse commands; one module per group (items, locations, stock, purchasing, reports, ...)
  services/   the rules: inventory (every stock change), lots (picking by expiry), catalog, costing, reorder,
              purchasing, prices, transfers, stocktake, audit
  repo/       SQL, one module per table group; returns model objects
  reports/    report rows, their fields, and output.py, which prints rows as table, CSV or JSON
  importer/   CSV import of items, stock and price lists
  config/     the settings schema and the INI loader
  db/         connection, transactions and migrations
  util/       decimals, dates, the clock, text cleaning
  model.py    dataclasses for items, locations, movements, lots, purchase orders, price lists, transfers
  labels.py   item, bin and lot labels as text or ZPL
  errors.py   the exceptions that become `stock: <message>` and exit status 2
vendor/tabletext/   table rendering library (vendored; see below)
tests/              unittest suite; fixtures in tests/fixtures
docs/               commands, configuration, design
```

The layers call downwards only: `cli` → `services`/`reports` → `repo` → `db`. Commands do no SQL and print
nothing but through `Context.out`/`Context.err`.

## Conventions

- Python 3.9: `from __future__ import annotations` at the top of every module; no `match`, no `X | Y` outside
  annotations, no `zip(strict=)`, no `tomllib`, no dataclass `slots`/`kw_only`.
- Money is `Decimal`, never float. Unit costs keep four decimals, values two, rounding half up
  (`util/decimals.py`). JSON output carries them as strings.
- Every stock change goes through `services/inventory.py`, which writes exactly one movement per change inside
  one transaction. Nothing else writes the `stock` table, or `lot_stock` (what each bin holds of each lot of an
  item that tracks lots) beyond turning lot tracking on and off.
- Errors a user can cause raise a `StockError` subclass from `errors.py`; `cli/app.py` turns it into
  `stock: <message>` on standard error and exit status 2. Use `UsageError("unknown field: x")` for bad
  arguments and `ValidationError(message, field)` for values that break a rule.
- Report output goes through `reports/output.py` (`write` with the `--format` value), so tables, CSV and JSON
  stay consistent. A report is a tuple of `Field`s plus rows that are dicts keyed by field name.
- Settings are declared once in `config/schema.py`; read them as `config["section.key"]`.
- Schema changes are a new step appended to `db/migrations.py`; never edit a released step.
- Dates in the database are UTC stamps `YYYY-MM-DDTHH:MM:SSZ`; take "now" from `util/clock.py`.

## vendor/tabletext

A copy of our table library, pinned to a release (`tabletext.__version__`). Do not edit it: upgrade by copying
a release over it and adapting stockroom's calls. Its `README.md` documents the API and its `CHANGELOG.md`
lists what changed between releases. stockroom imports it as `tabletext` (`stockroom/_vendor.py` puts `vendor/`
on the path).

## Changes

Add a line to [CHANGELOG.md](CHANGELOG.md) under the unreleased version for anything a user would notice.
