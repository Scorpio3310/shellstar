# Changelog

## 3.0.0 (2026-11-20)

A cleanup release. The interface is smaller and more regular, and a few defaults that surprised people are
gone. Everything below is a **breaking change**; each item says how to move a 2.x call over.

- **`render_rows()` is removed.** Build a table and render it:
  `tabletext.render(tabletext.Table.from_rows(headers, rows))`. `Table.from_rows()` takes the same `headers`,
  `rows` and `align` arguments `render_rows()` took.
- **Rendering is a function, not a method.** `Table.render(style=...)` is removed; call
  `tabletext.render(table, style=...)`.
- **`render()` no longer ends with a newline.** 2.x returned the table with a final `"\n"`; 3.0 returns it
  without, so `print(tabletext.render(table))` prints it as before. Code that wrote the result to a stream with
  `stream.write(...)` must add the newline itself.
- **`Table.add_row()` takes one iterable**, as `add_rows()` always did: `table.add_row([sku, qty])`, not
  `table.add_row(sku, qty)`. A mapping from column names to values is also accepted now.
- **`Column(fmt=...)` is now `Column(format=...)`.** The values it takes are unchanged: a format spec such as
  `".2f"`, or a callable.
- **The `"plain"` style is now called `"simple"`** and is the default. An unknown style name raises
  `StyleError` (a `TableError`, so a `ValueError`) instead of falling back to the default.
- **CSV output moved to `tabletext.csv`.** `Table.to_csv()` is removed; use `tabletext.csv.dumps(table)` for a
  string or `tabletext.csv.write(table, stream)`. Lines now end in `"\n"`; 2.x ended them in `"\r\n"`. Pass
  `lineterminator="\r\n"` to keep 2.x's output.
- **`max_width` includes the ellipsis, and the ellipsis is `"…"`.** In 2.x a cell longer than `max_width` was
  cut to `max_width` characters and `"..."` was added after them, so a clipped cell took `max_width + 3`
  characters. In 3.0 a clipped cell is exactly `max_width` characters, ending in `Column(ellipsis=...)`, which
  is `"…"` by default. For 2.x's output pass `ellipsis="..."` and a `max_width` 3 larger than before.

Also new in 3.0:

- The `"markdown"` style.
- `Column(title=...)`, a header that differs from the column's name.
- `Table.values(name)`, `Table.alignments()`, `render_lines()`.
- Booleans render as `yes` and `no`.

## 2.4.0 (2026-06-02)

- `render_rows()` takes `align`, a list of alignments, one per header.
- `Table.to_csv()` takes `delimiter`.
- Fixed: a `None` cell in a right-aligned column rendered as `None`.

## 2.3.1 (2026-03-18)

- Fixed: `"center"` alignment put the extra space on the left for odd padding.

## 2.3.0 (2026-01-27)

- Columns whose values are all numbers are aligned right unless `align` says otherwise.
- `Column(max_width=...)` clips long cells.

## 2.2.0 (2025-10-09)

- The `"grid"` style.
- `TableError` for rows of the wrong length; it used to be an `IndexError`.

## 2.1.0 (2025-07-15)

- `Column(fmt=...)`: a format spec or a callable for a column's cells.
- `Table.to_csv()`.

## 2.0.0 (2025-04-30)

- Tables are built from `Column` objects; 1.x took a list of header strings only.
- Python 3.7 or later.

## 1.2.0 (2024-11-02)

- `render_rows()` for one-shot tables.

## 1.0.0 (2024-06-20)

- First release: `Table`, `add_row()` and the `"plain"` style.
