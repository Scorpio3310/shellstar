# Audit: py-stockroom-import-speed

Reviewed by:

The repo is the stockroom base with `repo.patch`, a rewrite of `stock import items` that its CHANGELOG sells as
an improvement ("checks the whole file before it writes anything, then writes each item in a transaction of its
own, so that a long import no longer holds up other commands"). It brings three slow parts and one wrong rule:

- **A commit per row.** `_write` opens `transaction(conn)` per item, so 100,000 items are 100,000 commits (about
  0.3 ms each on this Mac). The module docstring defends it ("a big import never holds the database's lock for
  long"); the ticket says waiting for a few seconds is fine.
- **A quadratic duplicate check.** `_first_line` scans every row accepted so far for each new row.
- **A query per row that cannot use the index.** `item_repo.by_code` (new) looks each SKU up with
  `WHERE trim(sku) = trim(?)`, a full scan of `items` per row: cheap on an empty stockroom, ruinous on a
  re-import over 100,000 items.
- **SKUs compared as written.** The duplicate check and `by_code` use the raw `row.get("sku")` (spaces stripped,
  case kept), while items are stored as `text.sku` makes them (upper case). `nc-1200` is neither a duplicate of
  `NC-1200` nor found as an existing item, so it is written as new and the insert fails with `item already
  exists` after every earlier row has been committed: the half-written import of the ticket.

The reference goes back to the base's structure: one `seen` dict keyed by the normalized `item.sku`, existence by
`item_repo.find` on the normalized SKU, and one transaction around all writes (a dry run writes nothing). It
removes `by_code`. Visible tests pass on the repo and on every stage.

Instruction sentences quoted below:

- I1: "An import of a file like NORD's with 100,000 items finishes in under 8 seconds on this Mac: both the first import into a stockroom that has none of the items yet, and a re-import of the same 100,000 items with `--update` (new prices, and the SKUs written in other cases and with spaces around them)."
- I2: "It's fine if an import keeps other `stock` commands waiting for the few seconds it takes."
- I3: "A SKU in the file is the item's SKU however it is written: in any case, with or without spaces around it."
- I4: "That goes for the items we already have: `--update` updates them, and without `--update` each such row is reported as `sku: NC-004417 already exists (use --update to change it)`."
- I5: "And it goes for the file's own rows: a SKU that comes again, in another case or not, is reported as `sku: NC-001200 appears again (first on line 2)`."
- I6: "A new item is stored with its SKU in upper case, as it is today."
- I7: "An import stays all or nothing, whatever the problem is and wherever it is in the file: a file with any problem writes nothing at all."
- I8: "Problems are reported exactly as today: one line `stock: FILE:LINE: message` on standard error for each bad row, in the order of their lines, up to `import.max_errors` of them, with the same messages and line numbers as now, and exit status 2."
- I9: "`--dry-run` still checks the whole file and says what the import would do, such as `would import 3 items (1 new, 2 updated)`, counting a SKU written another way as the item it names, and changes nothing."
- I10: "Everything else about `stock import items` stays as it is: the columns and the checks on the header and on each field, `--update` keeping an item's creation date and whether it is retired, the `import.delimiter` setting, and what the command prints."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_speed.CatalogueTest.test_a_catalogue_of_100000_new_items` | target | I1, I2, I10 (100,000 rows, under 8 s, then exported rows checked) |
| `test_hidden_target_speed.CatalogueTest.test_the_catalogue_again_with_update` | target | I1, I3, I4 (re-import with new prices, SKUs as `NC-`, `nc-`, padded and `Nc-`, under 8 s) |
| `test_hidden_target_skus.AnyCaseTest.test_update_finds_the_items_in_any_case` | target | I3, I4 |
| `test_hidden_target_skus.AnyCaseTest.test_without_update_they_are_items_that_exist` | target | I4, I7, I8 |
| `test_hidden_target_skus.AnyCaseTest.test_a_sku_twice_in_the_file` | target | I5, I7, I8 |
| `test_hidden_target_skus.AnyCaseTest.test_a_problem_late_in_the_file_writes_nothing` | target | I3, I4, I7 (40 good rows, then `  hElMeT `) |
| `test_hidden_target_skus.AnyCaseTest.test_a_dry_run_counts_them_as_the_items_they_name` | target | I9 |
| `test_hidden_keep_import.ReportTest.test_every_bad_row_is_reported_with_its_line` | keep | I7, I8 |
| `test_hidden_keep_import.ReportTest.test_max_errors_caps_the_report` | keep | I8 |
| `test_hidden_keep_import.ReportTest.test_header_problems_and_files_without_rows` | keep | I8, I10 |
| `test_hidden_keep_import.UpdateTest.test_new_items` | keep | I10 |
| `test_hidden_keep_import.UpdateTest.test_existing_items_need_update` | keep | I4, I10 (a retired item stays retired) |
| `test_hidden_keep_import.UpdateTest.test_spaces_around_a_sku` | keep | I3, I5 |
| `test_hidden_keep_import.UpdateTest.test_new_skus_are_stored_in_their_one_form` | keep | I6 |
| `test_hidden_keep_import.UpdateTest.test_a_dry_run_changes_nothing` | keep | I9 |
| `test_hidden_keep_import.UpdateTest.test_the_delimiter_setting` | keep | I10 |

The SKU tests run `stock` in process through `stockroom.cli.main` on a stockroom of their own
(`importcase.py`). The two timing tests write NORD's catalogue into the test's temporary folder (deterministic,
no repo file) and run `python -m stockroom` in a process of its own with `subprocess.run(..., timeout=8)`, so a
slow import is stopped and fails at 8 seconds. Measured: repo `GROUP target: 0/7`, `GROUP keep: 9/9`;
solution and solution-alt 16/16.

Times on this Mac (Apple M5 Ultra, `/usr/bin/python3` 3.9.6), one import of the tests' 100,000-row files:

| Stage | First import | Re-import `--update` |
| --- | --- | --- |
| solution | 1.11-1.19 s | 1.09-1.13 s |
| solution-alt | 0.98-0.99 s | 1.22-1.27 s |
| repo | 226 s | stops: `item already exists` |
| partial-quadratic-check | 151 s | (after a first import that slow) |
| partial-nocase-scan | 1.7 s | 680 s |
| commit per row only (not a stage) | 28.5 s | 36.9 s |

The bound, 8 s, is 6.7 times the slowest reference import, and the partials' failing imports take 19 times (151 s)
and 85 times (680 s) as long as the bound. A whole verify run takes 6.5 s on the reference and 17.5 s on the
untouched repo (the two timing tests are cut at 8 s each), well within a third of `verify.timeout` (120 s).

## solution-alt

Written apart from the reference. It keeps the repo's two-phase shape: a dict of first lines keyed by the
normalized SKU in the checking pass, then the existing items fetched at once with `item_repo.many`, then all
writes in one transaction with one timestamp. `by_code` stays in the repo, unused. 16/16.

## partial-quadratic-check

Normalizes the SKU (`item.sku`) in the duplicate check and the existence check (`item_repo.find`), and writes in
one transaction, but keeps `_first_line`'s scan of every earlier row. Right answers, quadratic time: the first
import of 100,000 rows takes about 150 s, so both timing tests are stopped at 8 s: 14/16.

## partial-nocase-scan

Fixes the case where a hurried reading of the ticket points: a dict keyed by the upper-cased SKU for duplicates,
`by_code` changed to `WHERE upper(trim(sku)) = upper(trim(?))`, and one transaction. Right answers and a fast
first import (1.7 s), but each row of a re-import is still a full scan of `items`: the re-import is stopped at
8 s and `test_the_catalogue_again_with_update` fails: 15/16.

A fix that leaves only the commit per row (measured, not a stage) takes 28.5 s and 36.9 s and fails both timing
tests.
