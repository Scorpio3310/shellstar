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

`stock receive SKU QTY --to LOCATION [--cost PRICE] [--ref REF] [--note TEXT]`
: Units arrive. With `--cost` the item's unit cost takes the price in (see `stock.costing`).

`stock ship SKU QTY --from LOCATION [--ref REF] [--note TEXT]`
: Units leave. Shipping more than the bin holds is refused unless `stock.allow_negative` is on.

`stock move SKU QTY --from LOCATION --to LOCATION [--note TEXT]`
: Units go from one bin to another, in the same warehouse or another.

`stock adjust SKU QTY --bin LOCATION --reason TEXT`
: Sets what a bin holds to QTY, for damage, losses, a found box. Writes nothing when the level is already QTY.

`stock count SKU QTY --bin LOCATION`
: Records a cycle count: the bin holds QTY. The variance is booked, and the count is written to the ledger even
  when there is none, so the ledger shows when each bin was last counted.

## Purchase orders

`stock po new SUPPLIER [--expected DATE] [--note TEXT]`
: Starts a draft, numbered `PO-<year>-<n>`.

`stock po suggest SUPPLIER`
: Starts a draft holding everything of the supplier's that `low-stock` suggests ordering.

`stock po add NUMBER SKU QTY [--price PRICE]`, `stock po remove NUMBER SKU`
: Adds, changes or removes a draft's line. The price defaults to the item's unit cost. Only the supplier's own
  items can be ordered from them.

`stock po send NUMBER`
: Marks a draft as sent. Its expected date, when it has none, becomes today plus the supplier's lead time.

`stock po receive NUMBER --to LOCATION [--line SKU=QTY ...]`
: Books a delivery into one bin, each line at its order price, with the order number as the reference.
  Without `--line`, everything outstanding arrived. The order is `partial` until every line is in, then
  `received`.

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
  how many to order (topping up to the reorder point plus the reorder quantity, in whole `reorder.pack_size`
  packs) and how many days the stock must last.

## Stocktakes and checks

`stock stocktake sheet WAREHOUSE [--out FILE]`
: Writes a count sheet: every bin and item the warehouse holds, with the expected quantity and an empty
  `counted` column.

`stock stocktake post FILE [--dry-run]`
: Books the counts on a filled-in sheet. Rows left blank are skipped. A row whose expected quantity no longer
  matches the bin (stock moved since the sheet was printed) is refused. All or nothing.

`stock check`
: Replays the ledger and compares it with the stock levels; also reports negative levels that the settings do
  not allow, stock of retired items and purchase order lines received beyond what was ordered. Exits with
  status 1 when it finds anything.

## Import and export

`stock import items FILE [--update] [--dry-run]`
: Columns `sku`, `name`, `category`, optionally `unit`, `supplier`, `unit_cost`, `reorder_point`,
  `reorder_qty`. Existing items are refused unless `--update`.

`stock import stock FILE [--dry-run]`
: Columns `sku`, `location`, `qty`, optionally `unit_cost`, `reference`. Each row is a receipt.

Imports are all or nothing: every problem is reported as `FILE:LINE: message` (up to `import.max_errors`) and
nothing is written.

`stock export items|stock|movements [--out FILE]`
: CSV with CRLF line ends and full precision. The items and stock exports read back with `stock import`.

## Settings

`stock config show [--section S]`, `stock config check`
: Every setting and its value; whether the settings are valid. See [configuration.md](configuration.md).
