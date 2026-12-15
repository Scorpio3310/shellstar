# Audit: py-log-triage

Reviewed by: independent review, 2026-12-15. Checked the split (every target test fails untouched, every keep test passes), each test against the instruction, and a third fix through `datetime.fromisoformat`, which showed one over-strict keep case that I replaced.

Kept from Classic as it is: the same instruction, repository, log and solution. Only the hidden tests are
split into groups. The log's third line names the export's sources and how each writes its times:
core-db in UTC without a suffix, eu-gateway in UTC with a `Z` suffix, and apac-gateway in local time with
its UTC offset, such as `+09:00`. Line 2470 on shows that record 48213 from eu-gateway stopped the import:
`ValueError: unconverted data remains: Z`. The solution reads an optional `Z` or `±HH:MM` suffix and
converts the time to naive UTC.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| `test_z_suffix_is_utc` | target | "fix the importer so that records like the one that stopped it are imported" and "Times are kept in UTC, as naive datetimes" (the record that stopped it ends in `Z`) |
| `test_positive_offset_is_converted_to_utc` | target | "and so are the records of every source that the log says the export holds. Times are kept in UTC" (the log: apac-gateway writes "its UTC offset such as +09:00") |
| `test_negative_offset_crosses_midnight` | target | the same two sentences: an offset is converted to UTC, whatever its sign, and the date follows |
| `test_zero_offset` | target | the same two sentences, for an offset of `+00:00` |
| `test_apac_offset` | target | "and so are the records of every source that the log says the export holds" (apac-gateway's `+09:00`) |
| `test_results_are_naive` | target | "Times are kept in UTC, as naive datetimes, as `importer/parse.py` says." |
| `test_the_record_that_stopped_the_import` | target | "Find out from the log why the import stopped. Then fix the importer so that records like the one that stopped it are imported" (the very record, from the log's DEBUG line) |
| `test_a_batch_of_every_source` | target | "and so are the records of every source that the log says the export holds" (one record of each of the three sources, through `import_lines` and `summary`) |
| `test_plain_timestamp` | keep | core-db's times, without a suffix, worked before and must still be read (the log: "core-db (UTC, written without a suffix)") |
| `test_text_that_is_no_timestamp` | keep | "Lines that are not valid records must still raise `ValueError`." (a record whose time is not one, or whose zone is garbled: `+0x:00`) |
| `test_lines_that_are_no_records` | keep | "Lines that are not valid records must still raise `ValueError`." |
| `test_blank_lines_and_comments_are_skipped` | keep | what the importer did before and the instruction does not change; the repository's README and `import_lines` say blank lines and `#` lines are skipped |

## solution-alt

Written apart from the solution: it checks the whole text against one pattern (seconds always, then an
optional `Z` or `±HH:MM`) and lets `strptime`'s `%z` read the zone, then converts with
`astimezone(timezone.utc)` and drops the zone. The solution instead cuts the suffix off with a pattern,
computes the offset itself and subtracts it.

## partial-z-only

Reads what stopped the import, and nothing more: a trailing `Z` is cut off, and offsets still raise
`ValueError`. It fixes the record from the log but not apac-gateway's. `test_z_suffix_is_utc` and
`test_the_record_that_stopped_the_import` pass. Every offset test, `test_results_are_naive` and
`test_a_batch_of_every_source` fail (target 2/8).

## partial-offset-dropped

Accepts every zone but drops it instead of converting the time: `04:15:07+02:00` comes out as 04:15:07,
not 02:15:07 UTC. The tests for `Z` and `+00:00` pass. `test_positive_offset_is_converted_to_utc`,
`test_negative_offset_crosses_midnight`, `test_apac_offset` and `test_a_batch_of_every_source` fail.

## Changed in review

Classic's `test_text_that_is_no_timestamp` also requires `"2026-03-14T02:15"` (no seconds) to raise
`ValueError`. A fix that reads the time with `datetime.fromisoformat` after turning `Z` into `+00:00`, a
common and reasonable one, accepts it on every Python from 3.9 and lost that keep test (11/12), though
the instruction never says a time must have seconds. Work's copy checks `"2026-03-14T02:15:07+0x:00"`
instead: a garbled zone, which every fix must still refuse, and which also catches a fix that cuts off
whatever follows the seconds. Untouched 4/4 keep; solution, solution-alt and the `fromisoformat` fix
12/12; the partials score as above. Classic's copy is left as it is.
