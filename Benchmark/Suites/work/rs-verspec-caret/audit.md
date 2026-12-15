# Audit: rs-verspec-caret

Reviewed by: independent review, 2026-12-15. Checked each test against the ticket, that the README and docs still state the right rules for the agent to find, and in the VM that the repo, both solutions and both partials score as stated here; no change.

The base is verspec, a version and range library with a small CLI, correct as it is. repo.patch adds two
regressions in two modules, each in code that reads as deliberate and has a comment saying why: the caret ceiling
loses its 0.x arm (its doc comment now describes the wrong rule), so every 0.x caret except `^0.0.z` goes up to
1.0.0; and numeric pre-release identifiers compare as text, with a comment arguing that the lack of leading zeros
makes that safe. The README, docs/ranges.md and docs/precedence.md still describe the right behaviour, and the
visible tests pass on the repo because none of them exercises either case. The reference solution restores both
and adds a changelog entry, as AGENTS.md asks.

Instruction sentences quoted below:

- C1: "A caret keeps the left-most part that is not zero, however the version is written: `^0.2.3`, `^0.2` and `^0.2.x` stay below 0.3.0; `^0.0.3` matches 0.0.3 only; `^0.0` and `^0.0.x` stay below 0.1.0; `^0` and `^0.x` stay below 1.0.0; `^1.2.3` stays below 2.0.0, as it does today."
- C2: "That holds everywhere a caret is used: with a pre-release (`^0.2.3-beta.2`), inside `||` alternatives and comma lists, in `explain`, `max` and `min`, and for a bare version in a manifest requirement, which means a caret (`rand@0.8` is `^0.8`)."
- C3: "Numeric pre-release identifiers compare as numbers wherever versions are ordered or matched: sorting, `max`, `min`, the latest version, and ranges with pre-release bounds such as `>=1.0.0-alpha.2`."
- C4: "That includes numbers too large for 64 bits, which verspec accepts (`1.0.0-20260912093000123`). A number still ranks below an identifier with letters or hyphens."
- C5: "SemVer says identifiers made only of digits compare numerically, so alpha.10 is the newest of the three."
- K1: "Everything else must keep working exactly as it does now: parsing, error messages and their positions, how ranges print, the other operators, and the rule for when a pre-release matches."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `caret_on_0_minor_with_a_whole_version` | target | C1 (the reported case) |
| `caret_on_0_minor_with_the_patch_left_open` | target | C1 (`^0.2`, `^0.2.x`, `^0.2.*`) |
| `caret_below_0_1_0` | target | C1 (`^0.0`, `^0.0.x`, `^0.0.3`, `^0`) |
| `caret_bounds_on_0_x` | target | C1, C2 (`explain`) |
| `caret_on_0_x_pre_release` | target | C2 |
| `caret_on_0_x_in_sets_and_alternatives` | target | C2 (also `Range::intersects`, which uses the same bounds) |
| `picking_versions_with_a_0_x_caret` | target | C2 (`max_satisfying`, `min_satisfying`, the reported `match` command) |
| `manifest_requirements_on_0_x` | target | C2 (`rand@0.8`, the Cargo dialect, `resolve`) |
| `numeric_identifiers_compare_as_numbers` | target | C3, C5 |
| `the_specifications_example` | target | C5 (SemVer §11's own list, with beta.2 < beta.11) |
| `numbers_of_any_size` | target | C4 |
| `sorting_numbered_pre_releases` | target | C3 (the reported `sort` command) |
| `ranges_over_numbered_pre_releases` | target | C3 |
| `picking_among_numbered_pre_releases` | target | C3 (`max`, `min`, latest; the reported `max` command) |
| `versions_parse_into_their_parts` | keep | K1 |
| `versions_print_as_written` | keep | K1 |
| `version_errors_say_what_and_where` | keep | K1 |
| `ranges_print_tidily` | keep | K1 |
| `range_errors_say_what_and_where` | keep | K1 |
| `tilde_x_ranges_and_hyphens` | keep | K1 (the other operators) |
| `carets_from_1_0_0_on_and_their_edges` | keep | C1 (`^1.2.3`, `^0.0.3`, `^0`, `^0.x` already right) |
| `pre_releases_need_a_comparator_that_names_one` | keep | K1 (the pre-release rule) |
| `build_metadata_does_not_count` | keep | K1 |
| `ordering_that_already_worked` | keep | C4 (a number below letters), K1 |
| `command_line` | keep | K1 |

The tests are integration tests against the public API and `verspec::cli::run`, self-contained (no shared
module), two files per group. Every target test has at least one case the repo gets wrong. Measured in the VM
(rustc 1.100.1): repo `GROUP target: 0/14`, `GROUP keep: 11/11`; solution 25/25 three times alike, 0.9 s at
most; solution-alt 25/25. `cargo test` and `cargo clippy --all-targets` are clean on the base, the repo, the
solution and solution-alt.

The outputs in the instruction are the repo's own, from `cargo run -- …` in the VM.

## solution-alt

Written apart from the reference: the caret ceiling is an early return for major > 0 and a match on (minor,
patch) below it; numbers compare by their u128 value, falling back to the number of digits (leading zeros trimmed)
and then the digits for values beyond u128, with the text length as the last tie-break so that only equal text is
equal. No changelog entry.

## partial-caret-only

Fixes the caret and leaves the pre-release order as text. Fails the six precedence tests: `GROUP target: 8/14`,
keep 11/11.

## partial-reported-case

Fixes the pre-release order, and the caret only for the reported form: an arm for `^0.m.p` with a patch written,
so `^0.2.3` is right but `^0.2`, `^0.2.x`, `^0.0` and `^0.0.x` still go up to 1.0.0. Fails
`caret_on_0_minor_with_the_patch_left_open`, `caret_below_0_1_0`, `caret_bounds_on_0_x`,
`caret_on_0_x_in_sets_and_alternatives`, `picking_versions_with_a_0_x_caret` and `manifest_requirements_on_0_x`
(`rand@0.8` is `^0.8`): `GROUP target: 8/14`, keep 11/11.
