# Audit: py-stockroom-transfer-drift

Reviewed by: independent review, 2026-12-16. Checked each test against the ticket, ran them with the clock stockroom reads when not frozen set in 2027 (19/19: every test freezes it at 2026-03-14), and wrote a third solution of my own (the ledger netted per SKU and lot in one SQL query, lots sorted by expiry with undated ones as 9999-12-31, the value a Decimal sum of `line_value`), which scores 19/19 with the visible suite green; no change.

The repo is the stockroom base with `repo.patch`, which adds two features to transfers and changes one line of
lot picking, each with a plausible bug and all described in the CHANGELOG as ordinary work:

- **Cancelling a transfer in transit** (`services/transfers.cancel`, plus its help text, docs and a visible test).
  The new code moves each line's whole `qty` (not what is outstanding) out of the receiving warehouse's shared
  `TRANSIT` bin with `lots.move`, which picks lots first expiry first out from that bin rather than the lots this
  transfer sent, and it lets a `received` transfer through (it only refuses `cancelled`). With one transfer in
  transit and nothing received, all three bugs are invisible, which is what the visible test checks.
- **Lot picking** (`services/lots.pick`). The loop over `lot_repo.in_bin` (already in FEFO order: no-date last,
  then expiry, then arrival, then code) is wrapped in `sorted(..., key=received_on)` with the comment "The oldest
  stock goes first, so nothing is left at the back of the shelf". The base's visible lot tests receive every lot
  on the same day, so the stable sort changes nothing there; it breaks transfers, `ship` and `move` alike.
- **A `value` column in `transfer list` and `transfer show`** (`reports/transfers.py`). `show` prices each line
  with `decimals.line_value` (correct); `list` adds `outstanding * float(cost)` over the lines and rounds the float
  sum once with `"%.2f"`. Whole-cent costs, as in the visible tests, come out right.

The reference returns, per line, the `(lot, units)` pairs of `transfers.in_transit` (the ledger's record of what
this transfer sent and has not received) with `inventory.move` and the transfer's number as reference, refuses any
status other than draft, sent and partial, drops the `sorted()` in `pick`, and sums `line_value` per line with
`decimals.total`. Three independent causes in three modules, each with its own target tests.

Traps: the obvious cancel fix (`line.qty` → `line.outstanding`, refuse `received`) passes every non-lot test and
fails only on lots; the obvious value fix (Decimal instead of float) still rounds the total once; a FEFO fix that
makes moves skip expired lots, or that breaks ties on the lot code instead of arrival, fails the FEFO tests.

Instruction sentences quoted below:

- C1: "Cancelling a transfer in transit (sent or partly received) sends back exactly what that transfer still has in transit: for each line, the units it sent and that have not arrived, into the bin of the sending warehouse the line was taken from, as moves with the transfer's number as their reference."
- C2: "For an item that tracks lots, the same lots it sent, in the same quantities."
- C3: "A line that has arrived in full sends nothing back. What has arrived stays where it was received, and stock that other transfers have in transit is left alone: they can still be received in full afterwards. `stock transfer cancel` still prints `cancelled TR-2026-0031`."
- C4: "A transfer that has arrived in full cannot be cancelled: `stock transfer cancel` says `stock: TR-2026-0027 is received; only drafts and transfers in transit can be cancelled`, exits with status 2 and changes nothing."
- C5: "Cancelling a draft (nothing moves) and refusing to cancel a transfer that is already cancelled stay as they are."
- F1: "Lots leave a bin first expiry first out, however long ago they arrived: the lot with the soonest expiry date goes first, lots without an expiry date go after every dated lot, and lots with the same expiry date go in the order they arrived. That goes for sending a transfer, `stock ship` and `stock move` whenever no lot is named."
- F2: "Sending and shipping still pass over lots that are past their date; a move still takes them, and since they expire soonest, takes them first."
- V1: "A transfer's value in `stock transfer list` is what its lines are worth in `stock transfer show`, added up: each line's outstanding units times the item's unit cost, rounded half up to the cent, then the lines summed."
- V2: "That goes for every format (table, CSV, JSON) and for drafts too. A cancelled or received transfer stays at 0.00."
- K1: "Everything else about transfers, lots and shipping stays as it is, and `stock check` stays clean."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_cancel.CancelInTransitTest.test_a_partly_received_transfer_sends_back_what_is_still_on_its_way` | target | C1, C3, V2, K1 (the ticket's case: 120 of 200 bolts arrived, 80 go back; the cable line, all arrived, sends nothing; the other transfer's 150 are received after) |
| `test_hidden_target_cancel.CancelInTransitTest.test_a_transfer_received_in_full_cannot_be_cancelled` | target | C4, K1 (another transfer has 250 bolts in transit, so the repo's cancel succeeds and takes them) |
| `test_hidden_target_cancel.CancelLotsTest.test_the_lots_it_sent_go_back` | target | C2, C3 (two transfers of SEAL-W in transit, lots 2409 and 2403; cancelling the first returns 2409) |
| `test_hidden_target_cancel.CancelLotsTest.test_a_partly_received_transfer_sends_back_the_lots_still_on_their_way` | target | C1, C2, C3 (4 of lot 2409 still on the way; the transit bin also holds lot 2406, which expires sooner) |
| `test_hidden_target_fefo.FirstExpiryTest.test_a_transfer_sends_the_lot_that_expires_first` | target | F1 (the ticket's case: lot 2402 arrived later but expires first) |
| `test_hidden_target_fefo.FirstExpiryTest.test_shipping_passes_over_expired_lots_and_takes_the_next_to_expire` | target | F1, F2 (`stock ship`) |
| `test_hidden_target_fefo.FirstExpiryTest.test_a_move_takes_the_expired_lot_first` | target | F1, F2 (the expired lot arrived last; a move takes it first) |
| `test_hidden_target_fefo.FirstExpiryTest.test_lots_without_a_date_go_last_and_lots_with_the_same_date_by_arrival` | target | F1 (no-date lot N100 arrived first; B7 and A2 share a date, B7 arrived first) |
| `test_hidden_target_value.ValueTest.test_a_transfer_is_worth_what_its_lines_add_up_to` | target | V1 (the ticket's case: 25 × 0.1070 = 2.68 and 15 × 0.0230 = 0.35, 3.03 not 3.02) |
| `test_hidden_target_value.ValueTest.test_every_format` | target | V1, V2 (JSON and CSV; a draft's 1.61 + 0.81 = 2.42 not 2.41) |
| `test_hidden_target_value.ValueTest.test_only_what_is_still_in_transit_counts` | target | V1, V2 (partly received, cancelled, received) |
| `test_hidden_keep_transfers.TransferTest.test_sending_and_receiving` | keep | K1 (whole `transfer show` output with its value column, list value 48.50, then 0.00 once received) |
| `test_hidden_keep_transfers.TransferTest.test_cancelling_a_draft` | keep | C5, K1 |
| `test_hidden_keep_transfers.TransferTest.test_cancelling_a_transfer_nothing_has_arrived_of` | keep | C1, K1 (movements back with the transfer's number; a cancelled transfer is not received) |
| `test_hidden_keep_transfers.TransferTest.test_what_receiving_refuses` | keep | K1 |
| `test_hidden_keep_transfers.LotTest.test_a_transfer_leaves_expired_lots_behind` | keep | F2, K1 |
| `test_hidden_keep_transfers.LotTest.test_expired_stock_moves_to_quarantine` | keep | F2, K1 |
| `test_hidden_keep_transfers.LotTest.test_shipping_passes_over_expired_lots` | keep | F2, K1 (the "past their date" message) |
| `test_hidden_keep_transfers.LotTest.test_a_named_lot` | keep | F1 ("whenever no lot is named"), K1 |

The tests run commands in process through `stockroom.cli.main` on a stockroom of their own (`transfercase.py`),
with the clock frozen at 2026-03-14 noon and moved to earlier days to receive lots on different dates. Measured:
repo `GROUP target: 0/11`, `GROUP keep: 8/8`; solution and solution-alt 19/19. Verify takes about 2 seconds.

Every number in the ticket is what the repo does on the tests' stockroom: cancelling the 200-bolt transfer after
120 arrived puts 200 back in MAIN/A-01 and the other transfer's receipt fails with `30 on hand, 150 requested`
(the first target test without its cable line); the lots 2311 and 2402 are those of the first FEFO test; 3.02,
2.68 and 0.35 are the repo's `transfer list` and `transfer show` for the first value test.

## solution-alt

Written apart from the reference. Cancel walks the ledger itself: the net units per (SKU, lot) that the
transfer's moves put into and took out of transit, each returned with `lots.move` naming the lot; the status
check names `received` and `cancelled`. Picking sorts in Python with an explicit key, `(no date, expiry,
arrival, code)`. The value adds each line's outstanding units times cost, quantized half up to the cent in the
report itself, starting from `Decimal("0.00")`. 19/19.

## partial-outstanding-only

What a hurried fix of the cancel does: it sends back each line's `outstanding` units (skipping lines that have
arrived in full) and refuses a received transfer with the right message, but still with `lots.move`, which picks
first expiry first out from the shared transit bin. Lot picking and the value are fixed as in the reference.
Fails `test_the_lots_it_sent_go_back` and
`test_a_partly_received_transfer_sends_back_the_lots_still_on_their_way` (the wrong lot goes back to MAIN and the
other transfer then cannot be received): 17/19.

## partial-rounded-total

Swaps the floats for Decimals, `decimals.cents(sum(outstanding * cost))`, so the total is still rounded once, not
line by line. Cancel and picking are fixed as in the reference. Fails the three value tests (3.02 and 2.41 where
the lines add up to 3.03 and 2.42): 16/19.
