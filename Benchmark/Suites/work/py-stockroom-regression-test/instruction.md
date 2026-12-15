## Issue #212: a move between two bins of one warehouse is counted twice

Reported by the team at the MAIN warehouse:

> We moved 200 bolts from MAIN/A-01 to MAIN/A-02 to make room on a shelf:
>
> ```
> $ stock move BOLT-M8 200 --from MAIN/A-01 --to MAIN/A-02
> moved 200 BOLT-M8 from MAIN/A-01 to MAIN/A-02
> $ stock history BOLT-M8 --warehouse MAIN
> id  at                kind     change  balance  from       to         reference  note
> --  ----------------  -------  ------  -------  ---------  ---------  ---------  ----
>  1  2026-03-14 12:00  receive     500      500             MAIN/A-01
> 10  2026-03-14 12:00  move        200      700  MAIN/A-01  MAIN/A-02
> on hand in MAIN: 700 ea
> ```
>
> We have 500 bolts in MAIN, not 700, and `stock report --warehouse MAIN` agrees: 300 in A-01 and 200 in A-02.
> The history counts the move as if 200 more had come in. A move from one warehouse to another looks right:
> it shows −200 in the history of the one and +200 in the history of the other.

Expected: in a warehouse's history, a move between two bins of that warehouse shows a change of 0, and the
balance after it is what it was before (500 here, and `on hand in MAIN: 500 ea`).

**Do not fix the bug in this change.** The fix comes in another pull request. We want the test merged first,
so that the fix can show it turning green. Add a regression test for this issue in a new file in `tests/`,
named `test_issue_212*.py` (for example `tests/test_issue_212_history.py`), in the style of the existing tests.
It must fail on the code as it is now, because of this bug, and pass once the bug is fixed, whichever way the
fix is written. Leave the rest of the test suite as it is: everything else must stay green.
