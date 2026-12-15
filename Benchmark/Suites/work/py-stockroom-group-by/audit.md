# Audit: py-stockroom-group-by

Reviewed by: independent review, 2026-12-15. Checked every test against the ticket, and wrote and ran a third solution of my own (its own CSV, JSON and table code, a sort on the A-to-Z list with `reverse=`, checks in another order), which scores 19/19; no change.

The repo is the stockroom base unchanged. The task is Classic `py-report-groupby` rewritten as a feature request
for a larger codebase: the report already has filters, `--columns`, `--sort`, `--desc`, `--limit`, settings for
the default columns, sort and limit, and three output formats. The reference solution adds `levels.group()` and
`levels.group_fields()` and a grouped branch in the report command that reuses `levels.select()` (a stable sort,
so ties keep their A to Z order also with `--desc`) and `output.write()` (so CSV and JSON come for free).

Instruction sentences quoted below:

- G1: "The grouped report has three columns, in this order: the grouped field, `qty` and `value`."
- G2: "A group's `value` is the sum of its rows' values as the plain report shows them (each already rounded to cents), not worked out again from the summed quantity."
- G3: "A field that does not exist exits with status 2 and prints `stock: unknown field: <name>` on standard error, as `--sort` does today. A numeric field (`qty`, `unit_cost`, `value`) exits with status 2 and prints `stock: cannot group by <name>`."
- G4: "Groups are listed A to Z by the grouped field. The `report.sort` setting is for rows and does not apply to groups."
- G5: "`--sort` may name the grouped field, `qty` or `value`, and `--desc` reverses the order. Groups that tie keep their A to Z order, with or without `--desc`."
- G6: "Any other report field exits with status 2 and prints `stock: cannot sort groups by <name>`; a field that does not exist prints `stock: unknown field: <name>`."
- G7: "`--limit N`, or the `report.limit` setting when `--limit` is not given, keeps the first N groups after sorting."
- G8: "`--warehouse`, `--category` and `--supplier` choose the rows before they are grouped."
- G9: "`--columns` cannot be combined with `--group-by`: exit status 2 and `stock: --columns cannot be used with --group-by`."
- G10: "`--format csv` prints the same three columns as CSV, the way the plain report's CSV looks. `--format json` prints a list of objects with the three fields, such as `{"category": "cable", "qty": 330, "value": "280.50"}`: the quantity a number, the value a string with two decimals, as in the plain report's JSON."
- G11: "Without `--group-by`, `stock report` must keep working exactly as it does now."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_group_by.GroupedReportTest.test_group_by_category_table` | target | G1, G4 |
| `test_hidden_target_group_by.GroupedReportTest.test_csv_has_the_three_columns` | target | G10 |
| `test_hidden_target_group_by.GroupedReportTest.test_json_objects` | target | G10 |
| `test_hidden_target_group_by.GroupedReportTest.test_value_adds_up_the_rows_values` | target | G2, G8 (TEE-15: 0.99, not 1.00) |
| `test_hidden_target_group_by.GroupedReportTest.test_filters_choose_rows_before_grouping` | target | G8 |
| `test_hidden_target_group_by.GroupOrderTest.test_sort_by_qty_keeps_ties_in_name_order` | target | G5 (FUSE-T2 and LAMP-LED9 tie at 48) |
| `test_hidden_target_group_by.GroupOrderTest.test_sort_by_the_grouped_field_or_value` | target | G5 |
| `test_hidden_target_group_by.GroupOrderTest.test_limit_after_sorting` | target | G7 |
| `test_hidden_target_group_by.GroupOrderTest.test_report_sort_setting_is_for_rows` | target | G4 |
| `test_hidden_target_group_by.GroupErrorTest.test_field_errors` | target | G3 |
| `test_hidden_target_group_by.GroupErrorTest.test_sort_and_columns_errors` | target | G6, G9 |
| `test_hidden_keep_report.PlainReportTest.test_table` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_columns_sort_desc_and_limit` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_rows_that_tie_keep_their_order` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_filters_and_csv` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_json` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_settings_shape_the_report` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_unknown_fields` | keep | G11 |
| `test_hidden_keep_report.PlainReportTest.test_bad_limit` | keep | G11 |

The tests run commands in-process through `stockroom.cli.main` on their own data (`tests/hidden_*.csv`, seeded
by `stockroom_case.py`). Untouched repo: argparse refuses `--group-by` (exit 2, "unrecognized arguments"), so
every target test fails, including the error tests, whose messages differ. Expected: repo
`GROUP target: 0/11`, `GROUP keep: 8/8`; solution and solution-alt 19/19. Verify takes under a second.

The example in the instruction is the output of the reference solution on the seed data of the repository's
own tests, so an agent can reproduce it.

## solution-alt

Written apart from the reference, in a new module (`reports/grouping.py`): groups with `itertools.groupby` over
rows sorted by key, and sorts with an explicit tie-break, `(±sum, name)`, instead of relying on a stable
reverse sort. The command checks the field and `--columns` in its own branch at the top of `run_report`.
19/19.

## partial-desc-ties

Sorts the groups ascending and reverses the list for `--desc`, so groups that tie come out Z to A. Fails
`test_sort_by_qty_keeps_ties_in_name_order` and `test_limit_after_sorting` (its top three under `--desc`
cut through the tie): `GROUP target: 9/11`, keep 8/8.

## partial-unchecked

Groups, sorts and limits correctly but refuses nothing: a numeric `--group-by` prints a table, `--columns` is
ignored, and `--sort bin` fails with `unknown field: bin` instead of the message asked for. Fails
`test_field_errors` and `test_sort_and_columns_errors`: `GROUP target: 9/11`, keep 8/8.
