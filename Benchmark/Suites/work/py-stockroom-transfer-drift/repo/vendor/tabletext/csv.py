"""A Table as CSV.

Cells are formatted with their column's format but never clipped, and the header row holds the column titles.
Quoting is minimal: a cell is quoted when it holds the delimiter, a quote or a line break.

Lines end in ``"\\n"`` unless ``lineterminator`` says otherwise. (2.x's ``Table.to_csv()`` ended them in
``"\\r\\n"``; pass ``lineterminator="\\r\\n"`` for the same output.)
"""

from __future__ import annotations

import csv as _csv
import io

from .errors import TableError
from .table import Table


def _writer(stream, delimiter, lineterminator):
    if not isinstance(delimiter, str) or len(delimiter) != 1:
        raise TableError("the delimiter is one character, not %r" % (delimiter,))
    return _csv.writer(stream, delimiter=delimiter, lineterminator=lineterminator, quoting=_csv.QUOTE_MINIMAL)


def write(table, stream, *, header=True, delimiter=",", lineterminator="\n"):
    """Writes the table to a text stream."""
    if not isinstance(table, Table):
        raise TableError("csv.write() takes a Table, not %s" % type(table).__name__)
    writer = _writer(stream, delimiter, lineterminator)
    columns = table.columns
    if header:
        writer.writerow([column.title for column in columns])
    for row in table.rows:
        writer.writerow([column.full_text(value) for column, value in zip(columns, row)])


def dumps(table, **options):
    """The table as one CSV string. Takes the options ``write()`` takes."""
    buffer = io.StringIO()
    write(table, buffer, **options)
    return buffer.getvalue()
