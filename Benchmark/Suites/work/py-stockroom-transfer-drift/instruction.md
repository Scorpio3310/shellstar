**Transfers between MAIN and EAST no longer add up**

From the warehouse lead at EAST. Since we started moving stock between MAIN and EAST with `stock transfer`, our counts drift a little more every week. Three things we caught this month:

1. **Cancelling a transfer that is on its way.** TR-2026-0031 took 200 BOLT-M8 from MAIN/A-01. 120 arrived; the van broke down and the other 80 went back to MAIN, so we cancelled the transfer. MAIN/A-01 got 200 bolts back, not 80, and TR-2026-0033 (150 bolts, also on its way to EAST) could no longer be received: `stock: not enough BOLT-M8 in EAST/TRANSIT: 30 on hand, 150 requested`. Someone also cancelled TR-2026-0027 by mistake, a week after it had arrived in full, and it took bolts out of transit that belonged to another transfer. With the sealant, which we track by lot, the lots that came back from a cancelled transfer were not the ones it had sent.

2. **Lots.** On 2 March we sent 30 tubes of SEAL-W to EAST. The transfer took all 24 tubes of lot 2311, which came in January and is good until December, and only 6 of lot 2402, which came in February and expires at the end of March; the other 18 expired on the shelf at MAIN. Orders shipped from MAIN pick lots the same way.

3. **Value.** `stock transfer list` says TR-2026-0040 is worth 3.02 in transit. Its two lines in `stock transfer show` are worth 2.68 and 0.35, and accounts, who book each line on its own, have 3.03.

What we need:

- Cancelling a transfer in transit (sent or partly received) sends back exactly what that transfer still has in transit: for each line, the units it sent and that have not arrived, into the bin of the sending warehouse the line was taken from, as moves with the transfer's number as their reference. For an item that tracks lots, the same lots it sent, in the same quantities. A line that has arrived in full sends nothing back. What has arrived stays where it was received, and stock that other transfers have in transit is left alone: they can still be received in full afterwards. `stock transfer cancel` still prints `cancelled TR-2026-0031`.
- A transfer that has arrived in full cannot be cancelled: `stock transfer cancel` says `stock: TR-2026-0027 is received; only drafts and transfers in transit can be cancelled`, exits with status 2 and changes nothing. Cancelling a draft (nothing moves) and refusing to cancel a transfer that is already cancelled stay as they are.
- Lots leave a bin first expiry first out, however long ago they arrived: the lot with the soonest expiry date goes first, lots without an expiry date go after every dated lot, and lots with the same expiry date go in the order they arrived. That goes for sending a transfer, `stock ship` and `stock move` whenever no lot is named. Sending and shipping still pass over lots that are past their date; a move still takes them, and since they expire soonest, takes them first. That's how we clear expired stock into the quarantine bin, so it has to keep working.
- A transfer's value in `stock transfer list` is what its lines are worth in `stock transfer show`, added up: each line's outstanding units times the item's unit cost, rounded half up to the cent, then the lines summed. That goes for every format (table, CSV, JSON) and for drafts too. A cancelled or received transfer stays at 0.00.
- Everything else about transfers, lots and shipping stays as it is, and `stock check` stays clean.

Run the tests with `python3 -m unittest`.
