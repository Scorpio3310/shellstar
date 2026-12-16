# Design notes

## The ledger and the levels

Two tables hold stock. `movements` is the ledger: one row per receipt, shipment, move, adjustment or count,
never changed once written. `stock` holds the current level of each item in each bin, so reports need not add
up the ledger. `services/inventory.py` is the only code that changes either, and it changes both in one
transaction. `stock check` replays the ledger to prove the two agree.

A movement has a source bin, a target bin, or both:

| kind | from | to | effect |
| --- | --- | --- | --- |
| receive | | bin | + qty |
| ship | bin | | − qty |
| move | bin | bin | none overall |
| adjust, count | bin (a loss) or none | bin (a gain) or none | ± qty |

A bin that holds none of an item has no `stock` row for it.

## Lots

An item that tracks lots (`items.lot_tracked`) also has `lot_stock` rows: what each bin holds of each lot.
They add up, bin by bin, to the item's `stock` level there, and `stock check` says where they do not. A lot
(`lots`) belongs to one item and keeps the expiry date it first arrived with. Every movement of such an item
names its lot (`movements.lot`), so a lot can be traced from its receipt to where it went; a shipment that
takes two lots is two movements. `services/inventory.py` writes `lot_stock` along with `stock`; `services/lots.py`
picks lots first expiry first out and turns tracking on and off.

## Transfers

A transfer moves stock between warehouses in two steps, both ordinary moves with the transfer's number as
their reference: from the sending bins into the receiving warehouse's `TRANSIT` bin when it is sent, and from
there into a bin when it arrives. The ledger is the record of which lots are in transit for which transfer.
`transfers` and `transfer_lines` hold the plan and how much of each line has arrived.

## Price lists

`supplier_prices` holds one line per supplier and item: the price per unit, the pack the supplier sells it in
and their own code for it. Purchase order lines take the list price by default and must be whole packs; the
reorder suggestion for an item is rounded up to its own supplier's pack.

## Costs and values

An item has one unit cost, kept to four decimals. With `stock.costing = average` (the default) a receipt at a
price moves it to the weighted average of the stock on hand and the units received; with `last` the price
replaces it. Shipping, moving and counting never change it.

A row's value is its quantity times the unit cost, rounded half up to cents. The stock report rounds per row
(item and bin); the valuation rounds per item, as accounting asked, so the two can differ by a cent or two.

## Purchase orders

`purchase_orders` and `purchase_order_lines`. Statuses: `draft` → `sent` → `partial` → `received`, or
`cancelled` from `draft` or `sent` before anything arrived. A line's `received` grows with each delivery; a
delivery is a receipt per line with the order number as its reference.

## Schema history

| step | what it added |
| --- | --- |
| 1 | meta, items, warehouses, bins, stock, movements |
| 2 | suppliers; items.supplier |
| 3 | items.active, bins.note, movements.reference |
| 4 | purchase orders and their lines |
| 5 | lots (items.lot_tracked, lots, lot_stock, movements.lot), supplier_prices, transfers and their lines |
| 6 | bins.aisle, bins.rack, bins.level, read from the codes, which are rewritten in standard form everywhere |

`stock init`, `stock db migrate` (and opening any database) apply the steps a database has not had yet, all in
one transaction. Step 6 reads every bin's code first (`util/bincodes.py`) and refuses, changing nothing, when one
cannot be read or two of a warehouse would come out the same. A database from a newer stockroom is refused.

## Output

Reports are rows (dicts keyed by field name) plus a tuple of `reports.fields.Field`. `reports/output.py` prints
them as a table (through tabletext), CSV (through tabletext's CSV writer, CRLF line ends, as the accounting
package that reads our exports insists) or JSON (the standard library; Decimals as strings). Commands that are
not reports (`item show`, messages) print plain lines. Labels (`labels.py`) are their own format: framed text
or ZPL.
