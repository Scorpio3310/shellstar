# Audit: py-stockroom-event-replay

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: the ticket now says a repeated scan number is refused as today, naming where it first appears. The author had checked each test against the ticket, ran every stage's hidden tests and the visible suite (348 tests, green on repo, solution, solution-alt and both partials), reproduced the ticket's output on the repo, and checked on 200,000 random cases that the two ways of ordering (sort by each handheld's running latest time, and a merge of the handhelds' streams by their next scan's time) give the same order.

The repo is the stockroom base with `repo.patch`, which adds `stock import scans FILE...` (the handhelds'
end-of-shift JSON Lines files, each scan booked as a receipt, shipment, move or count, stamped with the scan's
time in UTC and referenced `SCAN H2#57`), a `reference` for `inventory.count`, the `ScansFailed` error for problems
from several files, docs, a CHANGELOG line and six visible tests. The importer books the files one after the
other, each in line order: right for one handheld's file, which is what the visible tests check (their one
two-file test has every scan of the first file before the second's).

The reference reads every file first, puts the scans in floor order (each handheld's scans by number, each
counting as made at the latest time its handheld had shown so far; then sorted by that time as an instant, the
handheld's code, the number), books them in that order, stamps each with the time it counts as made, and sorts
the problems back into file and line order.

Why a local model is likely to fail: the common fix, sorting every scan by its time, makes the ticket pass, and
so do most cases a model would think to try. What is left is a stated edge case with no obvious shape in the code:
a handheld whose clock went back. Sorting by time then puts that handheld's later scan before its earlier one
(partial-time-order). The rule that fixes it (a running maximum per handheld, or a k-way merge of the handhelds'
streams) has to be derived from the ticket, and the stamp has to follow it. Sorting the ISO text instead of the
instant (partial-text-order) also fails the mixed offsets. A third natural slip, listing problems in booking
order rather than file order, fails a keep test (checked: 13/14 with every target test passing).

Instruction sentences quoted below:

- O1: "The scans of one import are booked together, in the order they were made on the floor, whatever order the files are given in, however many handhelds' scans a file holds and however it is sorted."
- O2: "A handheld made its own scans in the order of their numbers (`seq`), and they are booked in that order, also when they are spread over several files."
- O3: "Between handhelds, the scan made earlier is booked first. Times are compared as instants, whatever their UTC offsets: `09:40:00+01:00` is before `08:45:00Z`."
- O4: "The handhelds set their clocks in the cradle, so a handheld's clock sometimes goes back. A scan stamped earlier than a scan with a lower number on the same handheld counts as made at the latest time that handheld had shown before it: it is booked after everything the other handhelds made before that time, and its movement is stamped with that time."
- O5: "Scans made at the same instant (to the second) by different handhelds are booked in the order of the handhelds' codes: H1's before H2's."
- O6: "Each movement is stamped, in UTC, with the time its scan counts as made, and has `SCAN <handheld>#<number>` as its reference, so `stock movements` and `stock history` list the scans in the order they were booked."
- O7: "A scan that can't be booked at its place in that order (say, a pick from a bin before anything was put in it) is a problem of its file and line, and nothing of the import is booked, even where the order of the files would have worked."
- K1: "Everything else stays as it is: the import is all or nothing; every problem is listed as `stock: FILE:LINE: message`, by the files in the order they were given and then by line; a scan number that appears twice in one import is refused; `--dry-run` books nothing; and the command says `booked 6 scans from 2 files`."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_the_tickets_files_in_the_order_given` | target | O1, O3, K1 (the ticket's first command: H1's file first; the repo refuses H1#102) |
| `test_the_tickets_files_the_other_way_round` | target | O1, O3, O6 (the ticket's second command; the count is "counted 148, expected 150", not 50) |
| `test_a_file_listing_the_newest_scan_first` | target | O1, O6 (both handhelds in one file, newest first) |
| `test_a_handhelds_scans_over_two_files_given_the_afternoon_first` | target | O2 (the afternoon's shipment needs the morning's receipt) |
| `test_times_with_different_utc_offsets_are_compared_as_instants` | target | O3, O6 (+01:00, Z and +02:00; as text the Z scan, a shipment from an empty bin, would sort first) |
| `test_a_handhelds_scans_go_by_their_numbers_where_its_clock_went_back` | target | O2, O4 (H2#71 at 10:57:12 after H2#70 at 10:59:58; by time alone it ships from an empty bin) |
| `test_a_scan_after_the_clock_went_back_is_stamped_as_made_with_the_scan_before_it` | target | O4, O6 (H2#71 stamped 09:59:58Z; H1's count at 10:58:30 before both) |
| `test_a_clock_set_back_by_hours_puts_the_other_handhelds_scans_first` | target | O4, O6 (H2#81 at 08:01 after H2#80 at 11:00 counts as 11:00, after H1's count at 10:30) |
| `test_scans_made_at_the_same_instant_go_by_the_handhelds_codes` | target | O3, O5 (10:00+01:00 and 09:00Z, H2's file given first) |
| `test_a_scan_that_cannot_be_booked_where_it_was_made_is_refused` | target | O7 (the files' order would have worked; the repo books both) |
| `test_one_handhelds_file` | keep | O6, K1 |
| `test_the_problems_are_listed_by_file_and_line_and_nothing_is_booked` | keep | K1 (booking order is h2.jsonl first; the list is h1.jsonl:2, h2.jsonl:1, h2.jsonl:2) |
| `test_a_scan_number_twice_is_refused` | keep | K1 |
| `test_a_dry_run_books_nothing` | keep | K1 ("would book 6 scans from 2 files", as the CLI's dry runs say) |

The target tests are `test_hidden_target_order.ShiftTest.*`, `.ClockTest.*` and `.RefusedTest.*`; the keep tests
are `test_hidden_keep_import.ImportTest.*`. They run `stock` in process through `stockroom.cli.main` on a
stockroom of their own (`scancase.py`), set up on 2026-03-12 and imported on 2026-03-14 with the clock frozen, and
read the result with `report`, `movements --since 2026-03-13 --format json` and `check`. Measured: repo
`GROUP target: 0/10`, `GROUP keep: 4/4`; solution and solution-alt 14/14.

Every number in the ticket is what the repo does on the tests' stockroom with the scans of `scancase.H1` and
`scancase.H2`: the refusal of `h1-0313.jsonl:2`, and the `stock history` table after the import in the other
order, copied from the repo's output.

## solution-alt

Written apart from the reference. Each handheld is a stream of its scans by number, and a heap merges the
streams by the time of each stream's next scan (handheld code on ties), keeping per handheld the latest time it
has reached for the stamp. The same order as the reference's sort by running maximum (checked on random cases).
Problems are kept in a dict keyed (file index, line) and listed sorted. 14/14.

## partial-time-order

The fix the ticket points at: all scans sorted by (time as an instant, handheld, number), each stamped with its
own time. Passes the ticket, the split files, the offsets and the ties (7/10), and fails the three clock tests:
H2#71 is booked before H2#70 and ships from an empty bin, and H2#81 moves stock that is not there yet. 11/14.

## partial-text-order

Sorts by the `at` text as written, then handheld and number. Text order is time order for handhelds on one
offset, so the ticket passes; the mixed offsets and the clock tests fail. 10/14.
