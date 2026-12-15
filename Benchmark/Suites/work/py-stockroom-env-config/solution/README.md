# stockroom

Inventory for a small warehouse, from the command line: items and suppliers, warehouses and bins, every
receipt, shipment, move, adjustment and count in one ledger, lots with expiry dates, purchase orders and
suppliers' price lists, transfers between warehouses, labels, and reports for people (tables), spreadsheets
(CSV) and scripts (JSON).

It is one Python package with no dependencies beyond the standard library (Python 3.9 or later) and a
SQLite database file.

```
$ stock init
database stockroom.db is ready (schema 5)
$ stock warehouse add MAIN --name "Main warehouse"
added warehouse MAIN (Main warehouse)
$ stock bin add MAIN/A-01
added bin MAIN/A-01
$ stock item add BOLT-M8 --name "Hex bolt M8 x 40, zinc plated" --category fasteners --cost 0.12
added BOLT-M8 (Hex bolt M8 x 40, zinc plated)
$ stock receive BOLT-M8 500 --to MAIN/A-01 --ref PO-2026-0001
received 500 BOLT-M8 into MAIN/A-01
$ stock report
sku      name                           warehouse  bin   qty  unit  value
-------  -----------------------------  ---------  ----  ---  ----  -----
BOLT-M8  Hex bolt M8 x 40, zinc plated  MAIN       A-01  500  ea    60.00
```

## Running it

From a checkout, any of:

```
python3 -m stockroom --help
bin/stock --help
```

`stock` finds its database in this order: `--db PATH`, the `STOCKROOM_DB` environment variable, then the
`store.path` setting (default `stockroom.db` in the current folder). `stock init` makes the database, or
brings an older one up to the current schema; every other command needs one to exist.

## Commands

| Command | What it does |
| --- | --- |
| `init` | make a database, or migrate one |
| `item add/list/show/edit/retire` | the catalogue |
| `supplier add/list` | who items are bought from, with their lead times |
| `warehouse add/list`, `bin add/list` | where stock is kept; a location is `WAREHOUSE/BIN` |
| `receive`, `ship`, `move`, `adjust`, `count` | change what the bins hold; each writes one movement |
| `lot track/untrack/list`, `expiring` | lots and expiry dates, first expiry first out |
| `transfer new/add/remove/send/receive/cancel/list/show` | send stock to another warehouse |
| `po new/add/remove/send/receive/cancel/list/show/suggest` | purchase orders |
| `price set/remove/list` | suppliers' price lists |
| `report` | stock levels, one row per item and bin |
| `valuation` | what the stock is worth, item by item |
| `movements` | the ledger |
| `low-stock` | what to reorder |
| `history` | one item's movements with the running balance |
| `stocktake sheet/post` | count a whole warehouse from a printed sheet |
| `check` | check the stock levels against the ledger |
| `import items/stock/prices`, `export items/stock/movements` | CSV in and out |
| `label item/bin/lot` | labels as text or ZPL |
| `config show/check` | the settings |

[docs/commands.md](docs/commands.md) has every option. Reports take `--format table|csv|json`.

Exit status 0 means the command did what it was asked. A usage error, a value that breaks a rule, a missing
record or a bad setting exits with status 2 and one line on standard error, such as
`stock: not enough BOLT-M8 in EAST/R-01: 120 on hand, 121 requested`. `stock check` exits with status 1
when it finds problems.

## Settings

Settings live in an INI file: `--config PATH`, else the file named by `STOCKROOM_CONFIG`, else
`./stockroom.ini` when there is one. `--set section.key=value` overrides one setting for one run. See
[docs/configuration.md](docs/configuration.md) and [stockroom.ini.example](stockroom.ini.example).

### Settings from the environment

Any setting can also come from an environment variable named `STOCK_<SECTION>_<KEY>` in upper case:
`STOCK_REPORT_LIMIT=50` sets `report.limit`, `STOCK_IMPORT_MAX_ERRORS=100` sets `import.max_errors`. That suits
containers and CI, where a config file is awkward to ship.

When a setting is given in more than one place, the first of these wins:

1. `--set section.key=value` on the command line;
2. the environment;
3. the config file;
4. the default.

A variable's value is read as the same setting's value in the file is, by the same rules: booleans take
`true/false`, `yes/no`, `on/off` or `1/0`, lists are comma-separated, and a relative path is relative to the
current folder, as with `--set`. A value the setting does not take, or a `STOCK_` variable that names no
setting, stops the command with exit status 2 and one line that names the variable, such as
`stock: STOCK_STORE_TIMEOUT: store.timeout: must be at least 1, not 0`.

`stock config show --sources` adds a column that says where each value comes from: `default`, `file`, `env`
or `--set`.

## Development

```
python3 -m unittest
```

runs the tests (a few seconds; each test makes its own database in a temporary folder). See
[AGENTS.md](AGENTS.md) for how the code is laid out and the conventions it keeps, and
[docs/design.md](docs/design.md) for the data model.

`vendor/tabletext` is a copy of our table-rendering library, which has its own README and CHANGELOG. It is
updated by copying a release over it, never edited in place.

## Licence

MIT. tabletext is MIT too; see `vendor/tabletext/LICENSE`.
