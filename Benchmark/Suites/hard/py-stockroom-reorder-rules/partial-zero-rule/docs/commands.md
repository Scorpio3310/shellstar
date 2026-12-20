# Commands

Every command takes the global options before its name:

```
stock [--db PATH] [--config PATH] [--set SECTION.KEY=VALUE ...] COMMAND ...
```

SKUs, warehouse and bin codes and supplier codes are upper-cased on the way in, so `stock ship bolt-m8 ...`
and `stock ship BOLT-M8 ...` are the same. A location is `WAREHOUSE/BIN`, such as `MAIN/A-01`. Quantities are
whole numbers.

## The catalogue

`stock item add SKU --name NAME --category CATEGORY [--unit UNIT] [--supplier CODE] [--cost COST]
[--reorder-point N] [--reorder-qty N]`
: Adds an item. A SKU is 2 to 32 letters, digits and dashes, starting with a letter or digit. Units: `ea`
  (default), `box`, `pack`, `pair`, `set`, `roll`, `m`, `kg`, `l`. Categories are kept lower-case. The cost is
  the unit cost, kept to four decimals.

`stock item list [--category C] [--supplier CODE] [--all]`
: Items by SKU with what is on hand. `--all` includes retired items, marked `(retired)`.

`stock item show SKU`
: One item, its cost and value, and the bins that hold it.

`stock item edit SKU [--name] [--category] [--unit] [--supplier CODE|''] [--cost] [--reorder-point]
[--reorder-qty]`
: Changes the fields given; `--supplier ''` clears the supplier.

`stock item retire SKU`
: Retires an item that holds no stock. A retired item keeps its history but takes no new stock.

`stock supplier add CODE --name NAME [--email ADDRESS] [--lead-days N]` and `stock supplier list`
: Suppliers. The lead time is used by `low-stock` and when a purchase order is sent.

## Locations

`stock warehouse add CODE --name NAME`, `stock warehouse list`
: Warehouses, listed with how many bins each has.

`stock bin add WAREHOUSE/BIN [--note TEXT]`, `stock bin list [--warehouse CODE]`
: Bins, listed with how many different items and how many units each holds.

## Changing stock

Each of these writes one movement to the ledger and changes the levels in the same transaction.

`stock receive SKU QTY --to LOCATION [--cost PRICE] [--ref REF] [--note TEXT] [--lot LOT [--expires DATE]]`
: Units arrive. With `--cost` the item's unit cost takes the price in (see `stock.costing`).

`stock ship SKU QTY --from LOCATION [--ref REF] [--note TEXT] [--lot LOT]`
: Units leave. Shipping more than the bin holds is refused unless `stock.allow_negative` is on.

`stock move SKU QTY --from LOCATION --to LOCATION [--note TEXT] [--lot LOT]`
: Units go from one bin to another, in the same warehouse or another.

`stock adjust SKU QTY --bin LOCATION --reason TEXT [--lot LOT]`
: Sets what a bin holds to QTY, for damage, losses, a found box. Writes nothing when the level is already QTY.

`stock count SKU QTY --bin LOCATION [--lot LOT]`
: Records a cycle count: the bin holds QTY. The variance is booked, and the count is written to the ledger even
  when there is none, so the ledger shows when each bin was last counted.

## Lots

Items whose batches matter (sealants, adhesives, anything with a shelf life or that a supplier might recall)
can track lots. A lot is the batch number the supplier printed, 1 to 24 letters, digits, `.`, `-` and `_`,
kept upper-case, with the expiry date it arrived with, or none. For such an item every receipt names its
`--lot` (and `--expires` the first time that lot arrives); adjusting and counting work on one lot. Shipping
and moving take `--lot`, or without it pick lots first expiry first out, one movement per lot:
`shipped 30 SEAL-W from MAIN/A-02: lot 2403 24, lot 2409 6`. A shipment passes over lots past their date (a lot
is good through its expiry day); a move does not, so expired stock can be moved to a quarantine bin. Naming an
expired lot with `--lot` ships it. Lots never go below zero, whatever `stock.allow_negative` says.

`stock lot track SKU [--lot LOT [--expires DATE]]`
: Starts tracking an item's lots. Stock it already holds goes into `--lot`, which is then required.

`stock lot untrack SKU`
: Stops tracking. The levels stay; the ledger keeps the lots it named.

`stock lot list [SKU] [--warehouse W] [--format F]`
: What each bin holds of each lot, by SKU, first expiry first, with the days left (negative once expired).

`stock expiring [--within DAYS] [--warehouse W] [--format F]`
: Lots held that expire within DAYS days (default 30), or already have, the soonest first, with what they are
  worth at the item's unit cost. The table ends with the total.

## Transfers

Stock sent from one warehouse to another travels in the receiving warehouse's `TRANSIT` bin, made the first
time it is needed: it counts as that warehouse's (so `low-stock --warehouse` sees it coming) and stays in the
valuation. Each step is a move with the transfer's number as its reference.

`stock transfer new FROM TO [--note TEXT]`
: Starts a draft, numbered `TR-<year>-<n>`.

`stock transfer add NUMBER SKU QTY --from BIN`, `stock transfer remove NUMBER SKU`
: Adds, changes or removes a draft's line: an item and the bin of the sending warehouse it is taken from
  (`A-01` or `MAIN/A-01`).

`stock transfer send NUMBER`
: Moves every line into transit, all or nothing. Items that track lots go first expiry first out, leaving lots
  past their date behind.

`stock transfer receive NUMBER --to BIN [--line SKU=QTY ...]`
: Moves what arrived from transit into a bin of the receiving warehouse, as the lots that were sent. Without
  `--line`, everything outstanding arrived. The transfer is `partial` until every line is in, then `received`.

`stock transfer cancel NUMBER`
: Cancels a draft.

`stock transfer list [--status S ...] [--open] [--warehouse W] [--format F]`, `stock transfer show NUMBER`
: Transfers by number, with units sent and still in transit; one transfer with its lines.

## Purchase orders

`stock po new SUPPLIER [--expected DATE] [--note TEXT]`
: Starts a draft, numbered `PO-<year>-<n>`.

`stock po suggest SUPPLIER`, `stock po suggest --all`
: Starts a draft holding everything of the supplier's that `low-stock` suggests ordering, at their list prices.
  `--all` starts one per supplier, skipping those whose suggestions come to less than
  `reorder.min_order_value`, and names the items that need ordering but have no supplier.

`stock po add NUMBER SKU QTY [--price PRICE]`, `stock po remove NUMBER SKU`
: Adds, changes or removes a draft's line. The price defaults to the supplier's list price, else the item's
  unit cost. An item can be ordered from its own supplier or from any supplier whose price list has it, in whole
  packs of what that supplier sells.

`stock po send NUMBER`
: Marks a draft as sent. Its expected date, when it has none, becomes today plus the supplier's lead time.

`stock po receive NUMBER --to LOCATION [--line SKU=QTY ...] [--lot SKU=LOT ...] [--expires SKU=DATE ...]`
: Books a delivery into one bin, each line at its order price, with the order number as the reference.
  Without `--line`, everything outstanding arrived. The order is `partial` until every line is in, then
  `received`. Items that track lots need their `--lot`.

## Reorder rules

An item's reorder point and reorder quantity can change with the season: a rule gives an item another point and
quantity from one day to another, both days included. While a rule is in effect it takes the place of the item's
own, everywhere `low-stock` suggestions are used (`low-stock` and `po suggest`). Purchasing plans for the day an
order placed today would arrive, so the rule that counts is the one in effect on today plus the item's lead
days (the `lead_days` that `low-stock` shows: the supplier's lead time, or `reorder.default_lead_days`, plus
`reorder.safety_days`). Outside every rule, the item's own point and quantity apply. A rule with a point of 0
stops the item being reordered in its season; a rule with a point above 0 reorders it even if its own point is 0.
Retired items are never reordered.

`stock reorder add SKU --from DATE --until DATE --point N --qty N`
: Adds a rule, numbered 1, 2, 3 ... in the order rules are added:
  `added rule 3 for FAN-30: 2026-06-01 to 2026-08-31, reorder at 40 (order 60)`. The rules of one item may not
  overlap, both days counted: a rule from 2026-06-30 overlaps one that ends that day, and the error names it
  (`stock: overlaps rule 3 for FAN-30 (2026-06-01 to 2026-06-30)`).

`stock reorder list [SKU] [--format F]`
: Rules by SKU, then by their first day: `id`, `sku`, `from`, `until`, `reorder_point`, `reorder_qty`. A table
  with none says `no reorder rules`.

`stock reorder remove ID`
: Removes a rule: `removed rule 3 for FAN-30`.

## Price lists

A supplier's price list line is what they charge per unit for an item, the pack they sell it in, and their own
code for it. It sets the default price of purchase order lines, the pack `low-stock` rounds suggestions up to
(instead of `reorder.pack_size`), and lets a second supplier be ordered an item from.

`stock price set SUPPLIER SKU PRICE [--pack N] [--supplier-sku CODE]`, `stock price remove SUPPLIER SKU`
: Sets or replaces a line; takes an item off a supplier's list.

`stock price list [--supplier S] [--sku SKU] [--format F]`
: Lines by supplier and SKU, with the item's unit cost and how the price compares with it (`-8.3%`). With
  `--sku`, every supplier's price for that item, cheapest first.

`stock po cancel NUMBER`
: Cancels an order nothing of which has arrived.

`stock po list [--status S ...] [--open] [--supplier CODE] [--format F]`, `stock po show NUMBER`
: Orders by number; one order with its lines. Units on sent and partly received orders count as on order for
  `low-stock`.

## Reports

Reports print a table by default; `--format csv` prints CSV (CRLF line ends) and `--format json` a JSON array
of objects. Tables and CSV show costs and values with `display.decimals` decimals; JSON carries values as
strings with two decimals and unit costs with four, and quantities as numbers. In tables, long names are
clipped with `...`.

`stock report [--warehouse W] [--category C] [--supplier S] [--columns LIST] [--sort FIELD] [--desc]
[--limit N] [--format F]`
: Stock levels, one row per item and bin. Fields: `sku`, `name`, `category`, `supplier`, `warehouse`, `bin`,
  `qty`, `unit`, `unit_cost`, `value` (qty times unit cost, rounded to cents). `--columns` picks and orders
  them (default: `report.columns`). `--sort` sorts by one field (default: `report.sort`): numbers by value,
  text A to Z; `--desc` reverses that. Rows that tie keep the order SKU, warehouse, bin, also with `--desc`.
  `--limit N` keeps the first N rows after sorting; 0 keeps all (default: `report.limit`). The filters choose
  rows before sorting. A field that does not exist, in `--columns` or `--sort`, exits with status 2 and
  `stock: unknown field: <name>`.

`stock valuation [--warehouse W] [--category C] [--format F]`
: What the stock is worth, one row per item, the value rounded once per item. The table ends with the total.

`stock movements [--sku SKU] [--kind K ...] [--since DATE] [--until DATE] [--warehouse W] [--limit N]
[--format F]`
: The ledger in the order things happened. Dates are `YYYY-MM-DD`, `today` or `yesterday`; `--until` includes
  that day.

`stock low-stock [--supplier S] [--warehouse W] [--format F]`
: Items whose stock on hand plus on order is at or below their reorder point, the furthest below first, with
  how many to order (topping up to the reorder point plus the reorder quantity, in whole packs of the
  supplier's price list, else of `reorder.pack_size`) and how many days the stock must last. An item with a reorder rule
  in effect on the day an order would arrive is judged by the rule's point and quantity (see Reorder rules).

`stock history SKU [--warehouse W | --bin LOCATION] [--since DATE] [--last N] [--format F]`
: One item's movements, each with the change it made and the balance after it: of all stock, or of one
  warehouse or bin (showing only the movements into or out of it). The balance is added up from the first
  movement, so it is right with `--since` and `--last` too. Items that track lots get a `lot` column. The table
  ends with what is on hand.

## Stocktakes and checks

`stock stocktake sheet WAREHOUSE [--out FILE]`
: Writes a count sheet: every bin and item the warehouse holds, with the expected quantity and an empty
  `counted` column. Where the warehouse holds items that track lots, the sheet has a `lot` column and a row per
  lot.

`stock stocktake post FILE [--dry-run]`
: Books the counts on a filled-in sheet. Rows left blank are skipped. A row whose expected quantity no longer
  matches the bin (stock moved since the sheet was printed) is refused. All or nothing.

`stock check`
: Replays the ledger and compares it with the stock levels; also reports negative levels that the settings do
  not allow, stock of retired items, purchase order and transfer lines received beyond what was ordered or
  sent, and bins whose lots do not add up to what they hold. Exits with status 1 when it finds anything.

## Import and export

`stock import items FILE [--update] [--dry-run]`
: Columns `sku`, `name`, `category`, optionally `unit`, `supplier`, `unit_cost`, `reorder_point`,
  `reorder_qty`. Existing items are refused unless `--update`.

`stock import stock FILE [--dry-run]`
: Columns `sku`, `location`, `qty`, optionally `unit_cost`, `reference`, `lot`, `expires`. Each row is a
  receipt.

`stock import prices FILE [--replace] [--dry-run]`
: Columns `supplier`, `sku`, `price`, optionally `pack` and `supplier_sku`: a supplier's price list as they
  send it. A row replaces the line the supplier had for the item. With `--replace` the file is the whole list
  of each supplier in it, and their lines it does not have are removed.

Imports are all or nothing: every problem is reported as `FILE:LINE: message` (up to `import.max_errors`) and
nothing is written.

`stock export items|stock|movements [--out FILE]`
: CSV with CRLF line ends and full precision. The items and stock exports read back with `stock import`.

## Labels

`stock label item SKU ...`, `stock label bin WHERE ...`, `stock label lot SKU LOT`, each with
`[--copies N] [--format text|zpl] [--out FILE]`
: Shelf labels for items, labels for bins (`WAREHOUSE/BIN`, or `WAREHOUSE` for all its bins) and box labels
  for a lot: the code large, a few lines of text and a barcode of the code. `text` (the default) frames each
  label for a sheet printer, the barcode as `*CODE*` for a Code 39 font; `zpl` is for a Zebra label printer
  (50 mm wide, 203 dpi, Code 128), each label printed `--copies` times (1 to 500).

## Settings

`stock config show [--section S]`, `stock config check`
: Every setting and its value; whether the settings are valid. See [configuration.md](configuration.md).
