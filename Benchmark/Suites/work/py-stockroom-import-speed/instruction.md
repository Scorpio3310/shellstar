**Importing NORD's catalogue takes minutes, and the monthly re-import stops halfway**

Every month NORD, our biggest supplier, sends their whole catalogue as one CSV for `stock import items`: about 100,000 rows, with all eight columns (`sku`, `name`, `category`, `unit`, `supplier`, `unit_cost`, `reorder_point`, `reorder_qty`), every row with `NORD` as the supplier. On the current build it has become unusable, in two ways.

**It is far too slow.** On this Mac a file of 10,000 of their rows takes a few seconds to import, one of 20,000 more than twice as long, and the whole catalogue several minutes, where it used to take seconds. Re-importing a catalogue we already have, with `--update`, is no better.

**The re-import stops halfway.** NORD's export writes some SKUs in lower or mixed case (`nc-004417`, `Nc-004418`) and pads others with spaces. December's re-import with `--update` stopped with

```
stock: item already exists: NC-004417
```

and by then it had already written every row above that one, so we were left with half a catalogue updated. Imports are meant to be all or nothing. A file that has the same part twice, once as `NC-001200` and further down as `nc-001200`, stops the same way, instead of reporting the second row as a duplicate.

What we need:

- An import of a file like NORD's with 100,000 items finishes in under 12 seconds on this Mac, the whole `stock import items` command from start to end: both the first import into a stockroom that has none of the items yet, and a re-import of the same 100,000 items with `--update` (new prices, and the SKUs written in other cases and with spaces around them). It's fine if an import keeps other `stock` commands waiting for the few seconds it takes.
- A SKU in the file is the item's SKU however it is written: in any case, with or without spaces around it. `nc-004417`, ` NC-004417 ` and `Nc-004417` all mean `NC-004417`. That goes for the items we already have: `--update` updates them, and without `--update` each such row is reported as `sku: NC-004417 already exists (use --update to change it)`. And it goes for the file's own rows: a SKU that comes again, in another case or not, is reported as `sku: NC-001200 appears again (first on line 2)`. A new item is stored with its SKU in upper case, as it is today.
- An import stays all or nothing, whatever the problem is and wherever it is in the file: a file with any problem writes nothing at all.
- Problems are reported exactly as today: one line `stock: FILE:LINE: message` on standard error for each bad row, in the order of their lines, up to `import.max_errors` of them, with the same messages and line numbers as now, and exit status 2.
- `--dry-run` still checks the whole file and says what the import would do, such as `would import 3 items (1 new, 2 updated)`, counting a SKU written another way as the item it names, and changes nothing.
- Everything else about `stock import items` stays as it is: the columns and the checks on the header and on each field, `--update` keeping an item's creation date and whether it is retired, the `import.delimiter` setting, and what the command prints.

Run the tests with `python3 -m unittest`.
