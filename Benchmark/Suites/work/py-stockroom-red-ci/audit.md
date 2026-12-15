# Audit: py-stockroom-red-ci

Reviewed by: independent review, 2026-12-15. Checked every expected table against the vendored 3.0 renderer and the CHANGELOG's migration notes (no hidden name is 30 to 32 characters long, where 2.4's and 3.0's clipping would differ), that no table holds booleans (3.0 would print them as yes/no) and every `"plain"` style is in a listed file, and that `bin list` is the one call site no visible test reaches; no change.

The repo is the stockroom base with stockroom's tabletext calls put back in their 2.4 form (`repo.patch`): the
vendored library is 3.0, so every table and CSV fails when it is printed (`TypeError` for `fmt=` and `add_row(*values)`,
`AttributeError` for `render_rows`, `Table.render`, `Table.to_csv`). Nothing fails on import. Fourteen of the
repository's test modules are red (59 tests); the other modules pass, `test_lots` and `test_labels` among them,
as lots and labels print no table.

Five places call tabletext: `reports/output.py` (every report, `supplier list`, `po show`, `lot list`,
`expiring`, `price list`, `history`, `transfer list`, `transfer show`), `cli/items.py` (`item list`),
`cli/locations.py` (`warehouse list`, and `bin list`, which no visible test runs), `cli/config_cmd.py` (`config
show`) and `exporting.py` (exports and stocktake sheets, with or without a lot column). The reference solution
is the base: 3.0 calls, `print()` for the newline, `lineterminator="\r\n"`, `ellipsis="..."` and the report
fields' `max_width` raised from 29 to 32 (40 for movement notes).

Instruction sentences quoted below:

- S1: "`python3 -m unittest` is red. Make it green without changing anything under `tests/` or `vendor/`."
- S2: "Nothing stockroom prints may change. Tables keep their columns, alignment and widths, clip long text with `...` at the width they did before, and end with a newline. CSV keeps its quoting and its CRLF line ends."
- S3: "That holds for every command that prints a table or CSV, including the ones the test suite never runs."
- S4: "Commands that print no table (receiving, shipping, moving and adjusting stock, JSON output, imports and their error messages, settings errors, `stock item show`, `stock check`) must work exactly as before."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_suite.RepositoryTestsTest.test_report` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_valuation` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_movements_report` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_low_stock` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_export` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_cli_items` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_cli_locations` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_cli_config` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_purchasing` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_stocktake_check` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_cli_lots` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_prices` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_history` | target | S1 |
| `test_hidden_target_suite.RepositoryTestsTest.test_transfers` | target | S1 |
| `test_hidden_target_tables.ReportTest.test_stock_report_table` | target | S2 (alignment, `...` at 32, final newline) |
| `test_hidden_target_tables.ReportTest.test_report_csv_quotes_and_line_ends` | target | S2 (quoting, CRLF) |
| `test_hidden_target_tables.ReportTest.test_report_with_no_rows` | target | S2 (an empty table is its header, rule and newline) |
| `test_hidden_target_tables.ReportTest.test_costs_follow_the_display_decimals` | target | S2 (the column format callable, `format=`) |
| `test_hidden_target_tables.ReportTest.test_valuation_table` | target | S2 (the newline before the total line) |
| `test_hidden_target_tables.ReportTest.test_movement_notes_are_clipped` | target | S2 (notes clip at 40) |
| `test_hidden_target_tables.ListTest.test_item_list` | target | S2 |
| `test_hidden_target_tables.ListTest.test_bin_list` | target | S3 (`bin list` has no visible test) |
| `test_hidden_target_tables.ListTest.test_warehouse_list` | target | S2 |
| `test_hidden_target_tables.ListTest.test_config_show` | target | S2 |
| `test_hidden_target_tables.CsvFileTest.test_export_items` | target | S2 (quoting, CRLF) |
| `test_hidden_target_tables.CsvFileTest.test_stocktake_sheet` | target | S2, S3 |
| `test_hidden_keep_commands.StockChangeTest.test_receive_move_and_adjust` | keep | S4 |
| `test_hidden_keep_commands.StockChangeTest.test_shipping_more_than_a_bin_holds` | keep | S4 |
| `test_hidden_keep_commands.StockChangeTest.test_movements_as_json` | keep | S4 |
| `test_hidden_keep_commands.OtherCommandTest.test_item_show` | keep | S4 |
| `test_hidden_keep_commands.OtherCommandTest.test_import_reports_every_bad_line` | keep | S4 |
| `test_hidden_keep_commands.OtherCommandTest.test_bad_setting` | keep | S4 |
| `test_hidden_keep_commands.OtherCommandTest.test_low_stock_counts_what_is_on_order` | keep | S4 (JSON output) |
| `test_hidden_keep_commands.OtherCommandTest.test_check` | keep | S4 |

The target tests run commands in-process through `stockroom.cli.main` on their own data (`tests/hidden_*.csv`,
seeded by `stockroom_case.py` with commands that print no table), so they need no fixture from the repo. Names
were chosen so that no clipped cell is 30 to 32 characters long (37 to 40 for notes): there, cutting 2.4's way
(29 + `...`) and 3.0's way (32 including `...`) would differ, and the visible tests already fix the widths at 32
and 40.

Expected results: repo `GROUP target: 0/26`, `GROUP keep: 8/8`; solution and solution-alt 34/34. Verify takes
about 6 s.

## solution-alt

Written apart from the reference. It leaves the fields' widths at 29 and widens every clipped column by the
length of `"..."` where columns are made; builds report tables in one `Table(columns, rows)` call; writes
`tabletext.render(...) + "\n"` instead of `print()`; takes CSV as a string from `tabletext.csv.dumps(...,
lineterminator="\r\n")`; and uses 3.0's mapping form of `add_row()` for the location lists and `add_rows()` for
exports. Five files instead of ten. 34/34.

## partial-tracebacks-only

Makes every call work with tabletext 3.0 and stops when the tracebacks are gone: tables are written without
their newline, CSV gets 3.0's `\n` line ends, and long cells are clipped to 29 characters ending in `…`. The visible
suite is still red (failures instead of errors). `GROUP target: 0/26`, keep 8/8.

## partial-covered-only

The reference fix everywhere the visible tests reach, so `python3 -m unittest` is green; `stock bin list`,
which no visible test runs, keeps its 2.4 calls and still raises `TypeError`. Fails `test_bin_list` only:
`GROUP target: 25/26`, keep 8/8.
