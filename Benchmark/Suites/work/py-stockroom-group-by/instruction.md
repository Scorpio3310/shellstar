**Feature request: `stock report --group-by FIELD`**

Purchasing wants totals per category, supplier or warehouse without copying the report into a spreadsheet. Please add `--group-by FIELD` to `stock report`: one row per value of that field, with the sum of `qty` and the sum of `value` over the report rows that have that value.

For example, with the sample stock the test suite sets up, `stock report --group-by category` prints:

```
category      qty   value
-----------  ----  ------
cable         330  280.50
consumables    18   19.80
fasteners    1670   98.40
safety         46  168.40
```

How it should behave:

- The grouped report has three columns, in this order: the grouped field, `qty` and `value`. A group's `value` is the sum of its rows' values as the plain report shows them (each already rounded to cents), not worked out again from the summed quantity.
- `--group-by` takes one of the report's text fields: `sku`, `name`, `category`, `supplier`, `warehouse`, `bin` or `unit`. A field that does not exist exits with status 2 and prints `stock: unknown field: <name>` on standard error, as `--sort` does today. A numeric field (`qty`, `unit_cost`, `value`) exits with status 2 and prints `stock: cannot group by <name>`.
- Groups are listed A to Z by the grouped field. The `report.sort` setting is for rows and does not apply to groups.
- `--sort` may name the grouped field, `qty` or `value`, and `--desc` reverses the order. Groups that tie keep their A to Z order, with or without `--desc`. Any other report field exits with status 2 and prints `stock: cannot sort groups by <name>`; a field that does not exist prints `stock: unknown field: <name>`.
- `--limit N`, or the `report.limit` setting when `--limit` is not given, keeps the first N groups after sorting.
- `--warehouse`, `--category` and `--supplier` choose the rows before they are grouped.
- `--columns` cannot be combined with `--group-by`: exit status 2 and `stock: --columns cannot be used with --group-by`.
- `--format csv` prints the same three columns as CSV, the way the plain report's CSV looks. `--format json` prints a list of objects with the three fields, such as `{"category": "cable", "qty": 330, "value": "280.50"}`: the quantity a number, the value a string with two decimals, as in the plain report's JSON.

Without `--group-by`, `stock report` must keep working exactly as it does now.
