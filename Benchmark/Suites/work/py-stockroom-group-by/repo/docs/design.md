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

`stock init` (and opening any database) applies the steps a database has not had yet. A database from a newer
stockroom is refused.

## Output

Reports are rows (dicts keyed by field name) plus a tuple of `reports.fields.Field`. `reports/output.py` prints
them as a table (through tabletext), CSV (through tabletext's CSV writer, CRLF line ends, as the accounting
package that reads our exports insists) or JSON (the standard library; Decimals as strings). Commands that are
not reports (`item show`, messages) print plain lines.
