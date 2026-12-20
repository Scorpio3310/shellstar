# Changelog

## 1.8.0 (unreleased)

- Purchase orders: `stock po new/add/remove/send/receive/cancel/list/show`, and `stock po suggest` for a
  draft of everything a supplier's items need. Units on order count for `low-stock`, which shows them in a new
  `on_order` column. Schema step 4.
- `stock stocktake sheet` and `stock stocktake post`: count a whole warehouse from a printed sheet.
- `stock check` compares the stock levels with the ledger.
- Settings `stock.costing` (`average` or `last`) and `reorder.min_order_value`.
- Vendored tabletext updated from 2.4.0 to 3.0.0. Output is unchanged.
- Lots: `stock lot track/untrack/list` and `--lot`/`--expires` on receiving, shipping, moving, adjusting,
  counting, `po receive` and `import stock`. Shipping and moving pick lots first expiry first out; shipping
  passes over expired lots. `stock expiring` lists what is past its date or soon will be, with its value.
  Stocktake sheets get a `lot` column where lots are held; `stock check` checks lots against the levels.
- Transfers between warehouses: `stock transfer new/add/remove/send/receive/cancel/list/show`, through the
  receiving warehouse's `TRANSIT` bin.
- Suppliers' price lists: `stock price set/remove/list` and `stock import prices`. Purchase order lines take the
  list price and must be whole packs; a supplier that lists an item can be ordered it from; low-stock rounds to
  the supplier's pack. `stock po suggest --all` drafts an order for every supplier.
- `stock history SKU`: an item's movements with the running balance, overall or per warehouse or bin.
- `stock label item/bin/lot`: labels as framed text or ZPL.
- Schema step 5.
- Receiving, shipping and moving stock of an item that tracks lots changes the bin's lot level in place, in one
  statement: `stock import stock` of a delivery note with many lots is about twice as fast.
- Fixed: a change to one item's lot also changed, or removed, the lot of the same number of another item in the
  same bin, so shipping could take stock that was not there and lots stopped adding up to the levels.

## 1.7.0 (2026-09-14)

- `stock import stock` for opening balances and delivery notes.
- `--dry-run` for both imports.
- `stock movements --warehouse`.
- Imports report every problem with its line, up to `import.max_errors`, instead of stopping at the first.

## 1.6.0 (2026-06-20)

- Vendored tabletext updated from 2.3.1 to 2.4.0.
- `stock export movements` adds the `reference` column.
- `--set section.key=value` overrides a setting for one run.

## 1.5.0 (2026-04-02)

- Items can be retired (`stock item retire`) and `stock item list --all` shows them. Schema step 3.
- Bins take a note; movements a reference (`--ref`).
- `stock low-stock --warehouse` for sites that reorder per warehouse.

## 1.4.0 (2026-01-19)

- Suppliers, with lead times; `stock low-stock` suggests what to order. Schema step 2.
- `stock config check`.

## 1.3.0 (2025-11-03)

- `stock report --format csv|json`; `valuation` and `movements` too.
- The stock report's columns, sort and limit can be set in `stockroom.ini`.

## 1.2.0 (2025-09-15)

- `stock count` for cycle counts.
- Values round half up, to cents, once per row.

## 1.1.0 (2025-08-01)

- `stock move` between warehouses.
- `stock export`.

## 1.0.0 (2025-06-30)

- First release: items, warehouses, bins, receive, ship, adjust, the stock report and the valuation.
