`report` is a small command that prints a sales CSV file as a table: `python3 -m report data/sales.csv`. It already has `--columns`, `--sort COLUMN`, `--desc` and `--limit N`. Its code is in `report/cli.py` (the options), `report/load.py` (reading, checking and sorting rows) and `report/render.py` (drawing the table).

Add an option `--group-by COLUMN` that sums the `amount` of the rows per value of that column:

- The output is the same kind of table as now, with two columns: the grouped column and `amount`, the sum of that group's amounts with two decimals. For example `python3 -m report data/sales.csv --group-by region` prints:

  ```
  region  amount
  ------  ------
  east     20.95
  north    22.60
  south    12.95
  ```

- Groups are sorted by the grouped column's value, A to Z.
- With `--group-by`, `--sort` may name the grouped column or `amount`: `--sort amount` sorts the groups by their sum, smallest first, and `--desc` reverses that. Groups with equal sums stay in A to Z order of their names, with or without `--desc`. `--limit N` keeps the first N groups after sorting.
- A column name that does not exist, given to `--group-by`, makes the command print `report: unknown column: <name>` to standard error and exit with status 2, as `--sort` does today.

Everything that works today must keep working as it does: the plain table, `--columns`, `--sort`, `--desc`, `--limit` and their error messages.

Run the tests with `python3 -m unittest discover -s tests`.
