# Configuration

stockroom reads its settings from four layers, each overriding the one before:

1. the defaults below;
2. one INI file: `--config PATH`, else the file named by the `STOCKROOM_CONFIG` environment variable, else
   `stockroom.ini` in the current folder if there is one;
3. environment variables `STOCK_<SECTION>_<KEY>`, in upper case: `STOCK_REPORT_LIMIT` for `report.limit`,
   `STOCK_IMPORT_MAX_ERRORS` for `import.max_errors`;
4. `--set section.key=value` on the command line, which may be repeated.

A setting is named `section.key` after its INI section. `stock config show` prints every setting with its
value, and with `--sources` where each value comes from (`default`, `file`, `env` or `--set`); `stock config
check` reads the settings and says whether they are valid.

A value from the environment is parsed as one in the file is; a relative path in it is relative to the current
folder, as one given with `--set` is. A `STOCK_` variable that names no setting is an error, as an unknown key in
the file is. (`STOCKROOM_CONFIG` and `STOCKROOM_DB` are not settings and keep their meaning.)

An unknown section or key, or a value a setting does not take, is an error: the command exits with status 2
and says where the bad value came from, such as
`stock: /srv/stock/stockroom.ini: report.limit: not a whole number: 'ten'` or
`stock: STOCK_REPORT_LIMIT: report.limit: not a whole number: 'ten'`.

| Setting | Type | Default | Meaning |
| --- | --- | --- | --- |
| `store.path` | path | `stockroom.db` | the database; a relative path in a file is relative to that file's folder |
| `store.timeout` | int 1–60 | `5` | seconds to wait for a database another process has locked |
| `display.decimals` | int 0–4 | `2` | decimals shown for costs and values in tables and CSV |
| `display.currency` | text | `EUR` | three-letter code shown with totals |
| `display.date_format` | text | `%Y-%m-%d` | how dates are shown (strftime) |
| `report.columns` | list | `sku,name,warehouse,bin,qty,unit,value` | the stock report's default columns |
| `report.sort` | text | `sku` | the stock report's default sort field |
| `report.limit` | int ≥ 0 | `0` | the stock report's default row limit; 0 for all |
| `import.delimiter` | text | `,` | the CSV delimiter of imported files and posted stocktake sheets |
| `import.encoding` | text | `utf-8` | the encoding of imported files |
| `import.max_errors` | int 1–1000 | `20` | problems an import lists before it stops |
| `stock.allow_negative` | bool | `false` | let `ship` take a bin below zero |
| `stock.costing` | choice | `average` | `average`: a receipt's price is averaged with the stock on hand; `last`: the last price paid becomes the unit cost |
| `reorder.default_lead_days` | int 0–365 | `7` | lead time for suppliers that state none |
| `reorder.safety_days` | int 0–365 | `2` | days of stock kept beyond the lead time |
| `reorder.pack_size` | int ≥ 1 | `1` | suggested quantities are rounded up to a multiple of this, for items whose supplier's price list gives no pack |
| `reorder.min_order_value` | decimal ≥ 0 | `0` | `po suggest` makes no draft worth less than this; 0 for no minimum |

Booleans take `1/0`, `true/false`, `yes/no` and `on/off`, in any case. Lists are comma-separated.

The database itself is chosen by `--db PATH`, else `STOCKROOM_DB`, else `store.path`.
