# tabletext 3.0

Plain-text tables for command-line tools. Pure Python, standard library only, Python 3.7 or later.

```python
import sys
import tabletext

table = tabletext.Table([
    tabletext.Column("sku"),
    tabletext.Column("name", max_width=20),
    tabletext.Column("price", format=".2f"),
])
table.add_row(["A-100", "Hex bolt M8 x 40, zinc plated", 0.35])
table.add_row({"sku": "B-200", "name": "Washer M8", "price": 0.05})

print(tabletext.render(table))
# sku    name                  price
# -----  --------------------  -----
# A-100  Hex bolt M8 x 40, z…   0.35
# B-200  Washer M8              0.05

tabletext.csv.write(table, sys.stdout)
```

## Interface

`Table(columns, rows=())`
: `columns` are `Column` objects or names. `rows` are added with `add_rows()`.

`Table.from_rows(headers, rows, align=None)`
: A table of plain columns, one per header. `align` is an optional list with one alignment per header.

`table.add_row(values)`, `table.add_rows(rows)`
: A row is an iterable with one value per column, or a mapping from column names to values.

`Column(name, *, title=None, align=None, format=None, max_width=None, ellipsis="…")`
: `align` is `"left"`, `"right"` or `"center"`; `None` aligns numbers right and the rest left. `format` is a
  format spec (`".2f"`) or a callable. `max_width` clips cells to that many characters, the ellipsis included.

`render(table, style="simple")`
: The table as text, without a trailing newline. Styles: `"simple"`, `"grid"`, `"markdown"`.

`csv.write(table, stream, *, header=True, delimiter=",", lineterminator="\n")`, `csv.dumps(table, **options)`
: The table as CSV: formatted but unclipped cells, the titles as the header row.

`TableError`, `ColumnError`, `StyleError`
: All are `ValueError`s.

## Upgrading from 2.x

See CHANGELOG.md, section 3.0.0: every breaking change there says how to move a call over.

## Licence

MIT. See LICENSE.
