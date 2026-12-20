# Audit: py-stockroom-reorder-rules

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: a keep test of the internal `reorder.suggestions` API was dropped, a message the ticket never states is no longer checked, and the ticket says `reorder list` takes a SKU in any case. Written by the task's author. Every expected number below was worked out by hand from the ticket's rules and then checked against the reference.

The repo is the stockroom base unchanged, at schema 5. An item has its own `reorder_point` and `reorder_qty`; `services/reorder.py` decides what needs ordering (`active`, point above 0, on hand plus on order at or below the point), how much (point plus quantity minus what is held and on order, at least 1, rounded up to the supplier's pack or `reorder.pack_size`), and the lead days (the supplier's or `reorder.default_lead_days`, plus `reorder.safety_days`). `stock low-stock` and `stock po suggest SUPPLIER|--all` both build on `reorder.suggestions`. The work spans a schema step, the model or a new module, a repository or SQL, the reorder service, the low-stock report's `reorder_point` column, a new CLI command registered in the app, the docs, the changelog, and the visible test that pins the schema number; the ticket names none of their files.

The reference adds schema step 6 (`reorder_rules`), a `ReorderRule` dataclass, `repo/reorder_rules.py`, `add_rule`/`remove_rule`/`rules` in the reorder service with the overlap check, and `cli/reorder.py`. In `suggestions` it works out the lead days first, looks up the item's rule on `today + lead_days`, and judges a copy of the item with the rule's point and quantity, so the report and the purchase orders follow without other changes.

The traps: the rule that counts is the one of the arrival day, not today's, and the arrival day differs per item (lead days per supplier, plus safety days); both ends of a rule are included, for the overlap check and for the arrival day; a rule's point of 0 must stop reordering, not fall back to the item's own point (`rule.point or item.point` is the easy mistake), and a rule's point above 0 must start it for an item whose own point is 0, which the existing `needs_order` refuses; the report's `reorder_point` column and `shortfall` (and so the row order) must show the rule's point; `po suggest` must follow too; an existing database must take the new table.

The hidden tests seed a stockroom of their own through the CLI (`reordercase.py`): BREEZE (5 lead days, so orders arrive 7 days later) and SALTCO (no lead time, so 7 + 2 = 9), six items, FAN-30 sold by BREEZE in packs of 6. They run `stock` in process with the clock frozen at noon UTC, on 2026-05-27 unless a test moves it. `old_schema.py` builds a schema 5 database with a copy of the base's SQL for steps 1 to 5.

Instruction sentences quoted below:

- C1: "`stock reorder add SKU --from DATE --until DATE --point N --qty N` adds a rule. Dates are written `YYYY-MM-DD`, and both days belong to the rule. Rules are numbered 1, 2, 3 … in the order they are added, and the command prints one line" with the example `added rule 1 for FAN-30: 2026-06-01 to 2026-08-31, reorder at 40 (order 60)` (for `fan-30`).
- C2: "`stock reorder list [SKU] [--format table|csv|json]` lists the rules, of one item or of all, by SKU and then by their first day, with the fields `id`, `sku`, `from`, `until`, `reorder_point` and `reorder_qty`, printed the way the other reports print theirs (in JSON the id and the two numbers are numbers, the dates strings). A table with no rules to show prints `no reorder rules` instead; JSON prints `[]`." and the example table.
- C3: "`stock reorder remove ID` removes a rule and prints `removed rule 1 for FAN-30`."
- E1: "Mistakes are refused as the other commands refuse them: one line on standard error, exit status 2, and nothing added or removed." and "An item that does not exist: `stock: no such item: NOPE-1` (also for `stock reorder list NOPE-1`). A rule that does not exist: `stock: no such reorder rule: 7`."
- E2: "A date that is not a date is refused as the other commands refuse one, naming the option: `stock: from: not a date (YYYY-MM-DD): 'June 1'`, `stock: until: …`. A last day before the first: `stock: until: 2026-05-31 is before from 2026-06-01`."
- E3: "`--point` and `--qty` take whole numbers, zero or more, and are refused in the words `stock item add` uses for a bad `--reorder-point`, with `point` or `qty` as the field: `stock: point: must not be negative: -5`, `stock: qty: not a whole number: '2.5'`."
- O1: "The rules of one item may not overlap, and both days of a rule count: a rule from 2026-06-30 overlaps one that ends on 2026-06-30, while one from 2026-07-01 does not, and rules of different items never conflict. An overlap is refused with the rule it overlaps: `stock: overlaps rule 1 for FAN-30 (2026-06-01 to 2026-08-31)`."
- R1: "An item with a rule in effect is judged by the rule's point and quantity instead of its own: it needs ordering when what is on hand plus what is on order is at or below the rule's point, and the suggestion tops it up to the rule's point plus the rule's quantity, rounded up to whole packs exactly as suggestions are rounded today. In `stock low-stock` the `reorder_point` column shows the rule's point and `shortfall` is worked out from it, so the order of the rows (the furthest below its point first) follows the rule too. `--warehouse` and `--supplier` work as they do now."
- A1: "the rule that counts is the one in effect on the day an order placed today would be delivered: today plus the item's lead days, the same `lead_days` that `stock low-stock` shows (the supplier's lead time, or `reorder.default_lead_days`, plus `reorder.safety_days`)." and the worked example (27 May, 5 + 2 days, 3 June; a rule from 1 June counts, one that ends on 31 May does not).
- A2: "On days without a rule in effect, the item's own reorder point and quantity apply as they do now."
- Z1: "A rule's point of 0 stops the item being reordered while the rule is in effect, even though the item's own reorder point is above 0"
- Z2: "a rule with a point above 0 gets an item reordered while it is in effect even if the item's own point is 0."
- Z3: "Retired items are never reordered, rule or not."
- P1: "`stock po suggest SUPPLIER` and `stock po suggest --all` draft what the suggestions say, so they order by the rules too."
- M1: "Databases made by the current release must keep working: when one is opened, it is brought up to date and takes rules like a new one."
- D1: "Document the three commands and how rules work in the command reference in `docs/`"
- K: "Without rules, everything about items, low-stock and purchase orders stays exactly as it is." and M1's "must keep working".

| Hidden test | Group | Requirement |
| --- | --- | --- |
| test_add_says_what_it_added | target | C1 (lower-case SKU upper-cased; numbered 1, 2; zeros allowed) |
| test_list_by_sku_then_first_day | target | C2 (table, csv and json; FAN-30's two rules by first day, not by id) |
| test_list_one_item_or_none | target | C2 (`no reorder rules`, `[]`, one SKU in any case), E1 (`reorder list NOPE-1`) |
| test_remove | target | C3, E1 (removing it again: `no such reorder rule: 2`) |
| test_add_refuses_what_breaks_a_rule | target | E1, E2, E3 (unknown item, `June 1`, `2026-02-30`, until before from, `-5`, `2.5`; nothing added) |
| test_a_rule_may_not_start_on_the_day_another_ends | target | O1 (both ends: a rule from the last day, and one up to the first day) |
| test_the_next_day_is_free_and_other_items_do_not_count | target | O1 (the next day after, the day before, another item on the same days), C1 |
| test_a_rule_inside_or_around_another_is_refused | target | O1 (inside, around, a one-day rule on the last day; free again after `remove`), C3 |
| test_a_database_made_before_rules_takes_them | target | M1, R1 (a schema 5 database takes a rule and low-stock uses it: 40 + 60 − 12 = 88, no pack there) |
| test_a_rule_in_effect_replaces_the_point_and_quantity | target | R1 (whole table on 1 July: FAN-30 first with point 40, shortfall 28, 88 in packs of 6 = 90) |
| test_what_is_on_order_counts_against_the_rules_point | target | R1 ("on hand plus what is on order is at or below the rule's point": 10 + 18 → 72; at exactly 40 → still listed, 60; above → gone) |
| test_outside_every_rule_the_items_own_point_applies | target | A2, R1 (20 September: FAN-30 back to point 10, last in the order) |
| test_one_warehouse | target | R1 (`--warehouse NORTH`: 8 on hand, 92 → 96) |
| test_a_rule_that_starts_before_an_order_would_arrive_counts | target | A1 (the ticket's example: on 27 May BREEZE's order arrives 3 June, so the rule from 1 June counts) |
| test_a_rule_that_ends_before_an_order_would_arrive_does_not | target | A1 (SHOVEL's rule ends 31 May, SALTCO's order arrives 5 June; on 22 May it arrives 31 May, the last day, so it counts: 38) |
| test_each_item_arrives_after_its_own_lead_days | target | A1 (BREEZE 7 days, SALTCO 9: the first day reached on 25 May and 27 May; `reorder.safety_days=0` moves both) |
| test_a_rule_reorders_an_item_whose_own_point_is_zero | target | Z2 (FAN-40: 6 + 12 − 3 = 15), A2 (gone again after the rule) |
| test_a_rule_with_point_zero_stops_reordering | target | Z1 (SALT-25 left out; `po suggest SALTCO` has nothing), P1, A2 |
| test_retired_items_are_never_reordered | target | Z3 (HOSE-15 listed by its rule, 10 + 20 − 0 = 30, then retired) |
| test_po_suggest_orders_what_the_rules_say | target | P1 (BREEZE's draft: FAN-30 90, FILTER-A 45, FAN-40 15) |
| test_po_suggest_all_leaves_out_what_a_rule_stops | target | P1, Z1 (`--all`: SALT-25 left out, SHOVEL by its rule: 15 + 5 − 12 = 8) |
| test_the_command_reference_describes_the_rules | target | D1 (`stock reorder add/list/remove`, `--from`, `--until`, `--point`, `--qty` in docs/commands.md) |
| test_low_stock_table | keep | K (whole table without rules) |
| test_one_warehouse_and_a_supplier | keep | K, R1 ("`--warehouse` and `--supplier` work as they do now") |
| test_packs_and_the_pack_size_setting | keep | K, R1 ("rounded up to whole packs exactly as suggestions are rounded today") |
| test_an_items_own_reorder_point_still_decides | keep | K, A2 (`item edit` changes what low-stock lists; at exactly the point is still listed) |
| test_po_suggest_for_one_supplier | keep | K, P1 |
| test_po_suggest_all_with_a_minimum_order | keep | K (`reorder.min_order_value` skip line and the unsourced item line) |
| test_a_database_from_before_is_brought_up_to_date | keep | M1, K (a schema 5 database keeps its item and stock, low-stock as before) |

## solution-alt

Written apart from the reference: its own module `services/seasons.py` with a frozen `Season` dataclass and dates as `date` objects, a table `seasonal_reorder` with other column names, the overlap check and the rule lookup as SQL (`first_day <= ? AND last_day >= ?`), and `cli/seasons.py` for the command, registered last. `suggestions` does not copy the item: it works out the point and quantity itself, and `Suggestion` gains a `season_point` field and a `reorder_point` property that the low-stock report now reads. Its own visible test and docs. It scores 29/29 (target 22/22, keep 7/7) and its visible suite passes.

## partial-today

The reference, but the rule is looked up on today's date instead of the arrival day: the common reading of "while it is in effect", which the ticket's arrival paragraph and example rule out. Everything about the commands, overlaps, zero points, the warehouse and purchase orders passes, because those tests stand well inside a rule. Fails "test_a_rule_that_starts_before_an_order_would_arrive_counts", "test_a_rule_that_ends_before_an_order_would_arrive_does_not" and "test_each_item_arrives_after_its_own_lead_days": target 19/22, keep 7/7.

## partial-zero-rule

The reference, but the rule's point and quantity replace the item's with `rule.reorder_point or item.reorder_point` (and the same for the quantity), so a rule of 0 falls back to the item's own. Arrival days, overlaps and a rule above 0 on an item with point 0 all pass. Fails "test_a_rule_with_point_zero_stops_reordering" and "test_po_suggest_all_leaves_out_what_a_rule_stops": target 20/22, keep 7/7.

## Why a local model is likely to fail

The commands, the table, the overlap check and the schema step are routine for a ~35B model that reads the codebase's patterns, and earn most target tests. The points are lost in the two rules that cut against the obvious code: a model that writes "is a rule in effect today?" (partial-today) misses the arrival day, which depends on each item's lead days plus safety days, and a model that writes `rule.point or item.point`, or keeps the existing `needs_order` guard on the item's own point of 0, gets the zero cases wrong (partial-zero-rule). Smaller misses are just as fatal to a full pass: forgetting that the report's `reorder_point` column and the row order must follow the rule, treating a rule's last day as exclusive, not updating the visible test that pins "schema 5", or leaving `po suggest` on the item's own numbers. A model that gets one of these wrong scores partial, so a full resolution needs every edge read from the ticket.
