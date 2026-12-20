**Two handhelds' scans don't import together**

Since `stock import scans` came in, Jana (handheld H1, picking) and Marko (handheld H2, who refills the pick bin MAIN/B-01) upload their scanners' files at the end of each shift. Yesterday's, 13 March:

```
$ stock import scans h1-0313.jsonl h2-0313.jsonl
stock: h1-0313.jsonl:2: not enough BOLT-M8 in MAIN/B-01: 0 on hand, 50 requested
```

But Marko moved 200 bolts into B-01 at 09:40 (his scan 57), before Jana picked 50 there at 10:05 (her scan 102). Given the other way round, the import goes through, and is wrong in a different way:

```
$ stock import scans h2-0313.jsonl h1-0313.jsonl
booked 6 scans from 2 files
$ stock history BOLT-M8 --bin MAIN/B-01
id  at                kind   change  balance  from       to         reference    note
--  ----------------  -----  ------  -------  ---------  ---------  -----------  ------------------------
 4  2026-03-13 08:40  move      200      200  MAIN/A-01  MAIN/B-01  SCAN H2#57
 8  2026-03-13 09:05  ship      -50      150  MAIN/B-01             SCAN H1#102
 9  2026-03-13 10:20  count      98      248             MAIN/B-01  SCAN H1#103  counted 148, expected 50
 6  2026-03-13 10:47  move     -100      148  MAIN/B-01  MAIN/A-02  SCAN H2#59
on hand in MAIN/B-01: 148 ea
```

(The handhelds are on local time, +01:00; stockroom shows UTC.) Jana counted 148 at 11:20, when B-01 should have held 150, so 2 were missing. Marko took 100 of them to A-02 at 11:47, so B-01 holds 48, not 148, and our books have 100 bolts that don't exist.

What we need:

- The scans of one import are booked together, in the order they were made on the floor, whatever order the files are given in, however many handhelds' scans a file holds and however it is sorted.
- A handheld made its own scans in the order of their numbers (`seq`), and they are booked in that order, also when they are spread over several files.
- Between handhelds, the scan made earlier is booked first. Times are compared as instants, whatever their UTC offsets: `09:40:00+01:00` is before `08:45:00Z`.
- The handhelds set their clocks in the cradle, so a handheld's clock sometimes goes back. A scan stamped earlier than a scan with a lower number on the same handheld counts as made at the latest time that handheld had shown before it: it is booked after everything the other handhelds made before that time, and its movement is stamped with that time.
- Scans made at the same instant (to the second) by different handhelds are booked in the order of the handhelds' codes: H1's before H2's.
- Each movement is stamped, in UTC, with the time its scan counts as made, and has `SCAN <handheld>#<number>` as its reference, so `stock movements` and `stock history` list the scans in the order they were booked.
- A scan that can't be booked at its place in that order (say, a pick from a bin before anything was put in it) is a problem of its file and line, and nothing of the import is booked, even where the order of the files would have worked.
- Everything else stays as it is: the import is all or nothing; every problem is listed as `stock: FILE:LINE: message`, by the files in the order they were given and then by line; a scan number that appears twice in one import is refused as it is today, naming where it first appears; `--dry-run` books nothing; and the command says `booked 6 scans from 2 files`.

Run the tests with `python3 -m unittest`.
