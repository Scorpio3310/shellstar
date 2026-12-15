# Audit: sh-pipeline

Reviewed by: independent review, 2026-12-15. Checked the split (spaces, headers and order fail untouched; the six keep tests pass before and after), each test against the instruction, and that both hashed summaries follow from the stated format; no change.

Kept from Classic as it is: the same instruction, repository and solution. Only the hidden tests are split
into groups and share their helpers in `pipeline_case.py`. The script has three faults: it splits file
names on spaces (`for f in $(ls ...)`), it counts every file's header line as an order, and it sorts the
totals as text with ties in no set order. The hidden data sets differ from the repository's, so a script
that depends on the repository's data fails.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| `test_output_of_files_with_spaces_and_brackets` | target | "It must work with any CSV files in `data/`, whatever their names, including names with spaces, and must not depend on the data in this repository." (the whole summary of data-a, by its hash) |
| `test_output_of_one_file_with_a_space` | target | the same sentence (data-b: one file, with a space in its name) |
| `test_a_customer_only_in_a_file_with_a_space` | target | the same sentence |
| `test_header_lines_are_not_counted` | target | "Each CSV file has the columns `date,customer,amount`, and its first line names them." |
| `test_largest_total_first_by_value` | target | "the largest total first" |
| `test_equal_totals_a_to_z` | target | "and customers with equal totals in A to Z order." |
| `test_exits_zero_with_plain_file_names` | keep | "`report.sh` sums each customer's orders over all the CSV files in `data/` and writes `out/summary.txt`." (what it did before for plain names) |
| `test_makes_out_when_it_is_missing_and_uses_it_when_it_is_there` | keep | "and writes `out/summary.txt`" (the script makes `out/` as before) |
| `test_leaves_only_the_summary_in_out` | keep | "and writes `out/summary.txt`" (and nothing else: the script removes its temporary file as before) |
| `test_three_fields_separated_by_tabs` | keep | "the customer's name, the number of orders and the total amount with two decimals, separated by tabs" |
| `test_counts_orders` | keep | "the number of orders" |
| `test_data_is_left_alone` | keep | "Do not change `data/`, `expected/` or `check.py`." (the script must not change its input) |

## solution-alt

Written apart from the solution: it passes the files to one `awk` as arguments (`set -- data/*.csv`,
then `"$@"`), skips each file's header with `FNR > 1`, prints with tabs directly, and sorts with
`-k3,3gr -k1,1` under `LC_ALL=C`. With no CSV file it writes an empty summary. The solution keeps the
temporary file, strips headers with `tail -n +2` per file, and sorts with `-k3,3nr`.

## partial-headers-counted

Quotes the file names and sorts the totals as numbers, but still sums every line, header lines too, so a
customer named "customer" appears. `test_header_lines_are_not_counted` and the two whole-summary tests
fail (target 3/6).

## partial-text-sort

Fixes the names and the headers but keeps the old `sort -k3 -r`, which orders the totals as text, last
first: "9.50" comes before "100.00". `test_largest_total_first_by_value`, `test_equal_totals_a_to_z`
and `test_output_of_files_with_spaces_and_brackets` fail (target 3/6).
