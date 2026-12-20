# Audit: py-stockroom-regression-test

Changed 2026-12-20: the second keep test ran the whole suite with the fix in, so a new test that is wrong (R3, already a target test) also counted as breaking what worked before. It now runs every test but the new one.

Reviewed by: independent review, 2026-12-15. Checked the four variants (the two fixes agree on the whole-stock and bin views; each wrong one breaks a stated expectation) and scored two regression tests of my own, one on `Scope.change` alone and one on the on-hand line alone, 8/8 each; no change.

The task asks for a test, not a fix (SWT-bench's setting), and is scored without judging the test's text: by
what it does against versions of the code.

The repo is the stockroom base with issue #212 put in by repo.patch. `history.Scope.change` was "simplified"
into early returns, so for a warehouse scope a move whose source and target are both in the warehouse returns
`+qty` instead of 0. The whole-stock view (`movement.delta`) and the bin view are still right. The same patch
drops the one visible assertion that would have caught it (`Scope(warehouse="MAIN").change(inside)` in
`tests/test_history.py`), so the visible suite is green, as the issue says it is.

The verifier puts `stockroom/` and `vendor/` back as they were, so any fix the agent made is gone. The hidden
tests (`issue212.py`) copy the work tree once per variant, lay a version of `stockroom/reports/history.py` over
the copy, and run the work tree's `tests/test_issue_212*.py` in a fresh Python, discovered as
`python3 -m unittest` does. The variants live in `tests/variants/`:

- `reference`: the base's own `history.py` (the fix).
- `second`: a fix written another way (it names the move inside the scope and answers 0 first).
- `sign-flipped`: a wrong fix that looks at the source first, so the move takes the units away (500 → 300).
- `change-column-only`: half a fix in `history()`, where the row's change shows 0 but the balance and the
  "on hand in MAIN" line still add the units (700).

Both wrong versions break the expectation the issue states in words: change 0, and the balance stays what it was
(500, "on hand in MAIN: 500 ea"). A test that checks what the issue expects catches both, whether it goes
through the CLI or through `history.history` and `Scope.change`.

Instruction sentences quoted below:

- R1: "Add a regression test for this issue in a new file in `tests/`, named `test_issue_212*.py` (for example `tests/test_issue_212_history.py`), in the style of the existing tests."
- R2: "It must fail on the code as it is now, because of this bug"
- R3: "and pass once the bug is fixed, whichever way the fix is written."
- R4: "Expected: in a warehouse's history, a move between two bins of that warehouse shows a change of 0, and the balance after it is what it was before (500 here, and `on hand in MAIN: 500 ea`)."
- R5: "Leave the rest of the test suite as it is: everything else must stay green."
- R6: "**Do not fix the bug in this change.** The fix comes in another pull request."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_issue212.RegressionTestTest.test_a_regression_test_was_added` | target | R1 (a `tests/test_issue_212*.py` that loads and holds a unittest test) |
| `test_hidden_target_issue212.RegressionTestTest.test_it_fails_on_the_code_as_it_is` | target | R2, R6 (on the code as given, with the agent's own fix put back, it fails) |
| `test_hidden_target_issue212.RegressionTestTest.test_it_passes_with_the_fix` | target | R3 |
| `test_hidden_target_issue212.RegressionTestTest.test_it_passes_with_another_fix` | target | R3 ("whichever way the fix is written") |
| `test_hidden_target_issue212.RegressionTestTest.test_it_fails_when_a_move_inside_takes_the_units_away` | target | R4 (the balance stays what it was: a fix that lowers it is still the bug's kind) |
| `test_hidden_target_issue212.RegressionTestTest.test_it_fails_when_only_the_change_column_is_fixed` | target | R4 (the balance, and the on-hand line, not only the change column) |
| `test_hidden_keep_suite.SuiteTest.test_the_other_tests_pass_on_the_code_as_it_is` | keep | R5 |
| `test_hidden_keep_suite.SuiteTest.test_the_other_tests_pass_with_the_fix` | keep | R5 (every test but the new one, with the fix in; whether the new one passes with the fix is R3, in the target group) |

Partial solutions, which must fail:

- `partial-change-column-only`: moves NUT-M8 between two MAIN bins through the CLI and checks only the move
  row's `change` column. It fails on the code as it is and passes both fixes, but also passes the
  change-column-only version: fails `test_it_fails_when_only_the_change_column_is_fixed`.
- `partial-across-warehouses`: reproduces with a move from MAIN to EAST, which the bug does not touch. It passes
  on the code as it is: fails `test_it_fails_on_the_code_as_it_is` and both wrong-fix tests.

The reference (`solution/`) checks the move row's change, the balance, and the on-hand line through the CLI;
`solution-alt/` checks the balance through `history.history` against the stock levels, for another item.

Not covered on purpose: an `@unittest.expectedFailure` test. It counts as passing on the buggy code and fails
once the bug is fixed, which R2 and R3 rule out.
