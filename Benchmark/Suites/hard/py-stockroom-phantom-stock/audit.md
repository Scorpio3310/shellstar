# Audit: py-stockroom-phantom-stock

Reviewed by: an independent reviewer who did not write the task, 2026-12-20: each hidden test checked against the ticket, the keep tests against what was there before, and the self-check run. Fixed after the review: the stocktake sheet's wording in the ticket. The author had checked each test against the ticket, ran every stage's hidden tests and the visible suite (342 tests, green on repo, solution, solution-alt and both partials), and reproduced the ticket's output on the repo.

The repo is the stockroom base with `repo.patch`, which rewrites `repo/lots.change` as a speed-up ("changes the
bin's lot level in place, in one statement", says the CHANGELOG): an `UPDATE lot_stock SET qty = qty + ?` when the
bin has the lot, an `INSERT` when it has not, a `DELETE` when the lot runs out. The `UPDATE` and the `DELETE` match
on lot, warehouse and bin but not on the SKU, while `lot_stock`'s key is (sku, lot, warehouse, bin). As long as
no two items in one bin have lots with the same number, which is true of every visible test, nothing changes.

When two items do (NORD numbers its batches by year and week, so GLUE-PU and SEAL-W both have a lot 2609 in
MAIN/A-02), receiving 24 SEAL-W finds no SEAL-W row, so `level` is 0 and the new level 24, but the `UPDATE` hits
the GLUE-PU row (10 → 34) and reports one row changed, so no SEAL-W row is inserted. Shipping 20 GLUE-PU then
passes `_take_lot` (the lot says 34), and the item's bin level, which nothing checks for lot items, goes to -10.

Why a local model is likely to fail: the symptom is in shipping and the ticket is about a shipment, so the obvious
fix is a bin-level check in `inventory.ship`/`_take_lot` (partial-bin-check), which makes the ticket's own command
refuse with the right message. The cause is two layers down, in the repository module, in a function the visible
tests cover well; finding it means reproducing the ticket, noticing that `lot list` is already wrong right after
the two receipts, and reading the SQL. Fixing only the `UPDATE` (partial-update-only) is the second trap: the
`DELETE` that empties one item's lot also removes the other's.

Instruction sentences quoted below:

- S1: "Shipping, moving and sending a transfer never take more of an item than its bin holds. On the stockroom above, `stock ship GLUE-PU 20 --from MAIN/A-02` is refused with `stock: not enough GLUE-PU in MAIN/A-02: 10 on hand, 20 requested`, exits with status 2 and changes nothing."
- S2: "Each item's lots are its own, whatever else is in the bin. Receiving, shipping, moving, counting or adjusting an item, and sending or receiving a transfer of it, changes what the bins hold of that item's lots and nothing of any other item's, also where another item in the same bin has a lot with the same number. Where a lot runs out in a bin, the other items' lots stay there."
- S3: "What the bins hold of an item's lots always adds up to what they hold of the item, and `stock check` finds nothing wrong. So after the two receipts above, `stock lot list` shows 10 GLUE-PU and 24 SEAL-W of lot 2609 in A-02, and each can be shipped from its own 2609: picking first expiry first out goes by the item's own lots and their dates."
- S4: "`stock expiring` and the stocktake sheet show what each item really holds of each lot, with its value."
- K1: "Everything else about lots, shipping and moving stays as it is, for items that track lots and for those that don't."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_shipping_more_than_the_bin_holds_is_refused` | target | S1 (the ticket's command, on its dates; the levels are unchanged) |
| `test_each_item_keeps_its_own_lot` | target | S2, S3 (`lot list` after the two receipts; `check` clean) |
| `test_each_item_ships_from_its_own_lot` | target | S2, S3 (4 glue and 6 sealant out of their own 2609) |
| `test_a_lot_that_runs_out_leaves_the_other_items_lot_in_the_bin` | target | S2 ("Where a lot runs out"), S3 |
| `test_moves_into_and_out_of_a_bin_where_the_other_item_has_that_number` | target | S2 (moving), S3 |
| `test_counting_one_items_lot_and_shipping_the_other` | target | S2 (counting, shipping, adjusting, receiving), S3 |
| `test_a_transfer_sends_and_receives_each_items_own_lot` | target | S2 (sending and receiving a transfer; EAST/R-01 holds GLUE-PU 2609), S3 |
| `test_first_expiry_first_out_counts_only_the_items_own_lots` | target | S3 ("picking first expiry first out goes by the item's own lots") |
| `test_expiring_and_the_count_sheet_show_what_each_item_holds` | target | S4 (values 10 × 6.80 and 24 × 4.20; the sheet's expected column) |
| `test_first_expiry_first_out` | keep | K1 |
| `test_shipping_more_than_the_lots_hold_is_refused` | keep | K1 |
| `test_expired_lots_are_passed_over` | keep | K1 (the "past their date" message; a move takes the expired lot) |
| `test_counting_and_adjusting_one_lot` | keep | K1 |
| `test_two_items_with_lots_of_different_numbers` | keep | K1 |
| `test_a_transfer_of_lots` | keep | K1 (a partial receipt leaves the rest in EAST/TRANSIT) |
| `test_shipping_and_moving` | keep | K1 (an item that tracks no lots) |

The target tests are `test_hidden_target_lots.SharedLotNumberTest.*`; the keep tests are
`test_hidden_keep_lots.OneItemsLotsTest.*` and `test_hidden_keep_lots.ItemsWithoutLotsTest.test_shipping_and_moving`.
They run `stock` in process through `stockroom.cli.main` on a stockroom of their own (`lotcase.py`: MAIN and
EAST, BOLT-M8 without lots, SEAL-W and GLUE-PU with lots), the clock frozen at 2026-03-14 noon and moved to earlier
days for the receipts. Measured: repo `GROUP target: 0/9`, `GROUP keep: 7/7`; solution and solution-alt 16/16.

Every number in the ticket is what the repo does on the tests' stockroom: `shipped 20 GLUE-PU from MAIN/A-02:
lot 2609 20`, then the report's -10 and the three lines of `stock check` (its lot sum of 14 is 10 + 24 - 20).

## solution-alt

`change` goes back to `level` + `set_level`, which already keys the row on all four columns, and the speed-up's
CHANGELOG line is replaced by a line saying so. 16/16.

## partial-bin-check

The local fix the symptom points at: `_take_lot` also refuses when the item's bin level is below the count. The
ticket's command is refused with the right message (1/9), but the lots are still wrong after the receipts, so
`lot list`, `expiring`, the sheet, `check`, transfers and first-expiry picking all fail. 8/16.

## partial-update-only

Adds `sku = ?` to the `UPDATE` only. Receipts and partial shipments are right (6/9), but a lot that runs out still
deletes the other item's row of that number: the run-out, move and transfer tests fail. 13/16.
