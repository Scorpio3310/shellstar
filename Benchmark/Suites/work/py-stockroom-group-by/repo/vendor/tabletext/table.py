"""A table: its columns and the rows added to it. A Table holds raw values; rendering turns them into text."""

from __future__ import annotations

from collections.abc import Mapping

from .columns import Column, as_column
from .errors import ColumnError, TableError


class Table:
    """Columns and rows.

    >>> table = Table(["sku", Column("qty", align="right")])
    >>> table.add_row(["A-1", 3])
    >>> table.add_row({"sku": "B-2", "qty": 12})
    >>> len(table)
    2
    """

    def __init__(self, columns, rows=()):
        self._columns = [as_column(spec) for spec in columns]
        if not self._columns:
            raise ColumnError("a table needs at least one column")
        names = [column.name for column in self._columns]
        doubled = sorted({name for name in names if names.count(name) > 1})
        if doubled:
            raise ColumnError("column names must differ: %s" % ", ".join(doubled))
        self._rows = []
        self.add_rows(rows)

    @classmethod
    def from_rows(cls, headers, rows, align=None):
        """A table of plain columns named by ``headers``, holding ``rows``.

        ``align`` is an optional sequence of alignments, one per header (``None`` for automatic).
        This is what 2.x's ``render_rows()`` built before rendering.
        """
        headers = list(headers)
        if align is not None:
            align = list(align)
            if len(align) != len(headers):
                raise ColumnError("%d alignments for %d headers" % (len(align), len(headers)))
            columns = [Column(header, align=how) for header, how in zip(headers, align)]
        else:
            columns = [Column(header) for header in headers]
        return cls(columns, rows)

    @property
    def columns(self):
        return tuple(self._columns)

    @property
    def rows(self):
        return tuple(tuple(row) for row in self._rows)

    def __len__(self):
        return len(self._rows)

    def __repr__(self):
        return "Table(%s, %d rows)" % (", ".join(column.name for column in self._columns), len(self._rows))

    def column(self, name):
        for column in self._columns:
            if column.name == name:
                return column
        raise KeyError(name)

    def add_row(self, values):
        """Adds one row: an iterable with one value per column, in order, or a mapping from column names to
        values (a name that is missing is ``None``; a name the table does not have is an error)."""
        if isinstance(values, (str, bytes)):
            raise TableError("a row is a sequence of values or a mapping, not a string")
        if isinstance(values, Mapping):
            unknown = sorted(set(values) - {column.name for column in self._columns})
            if unknown:
                raise TableError("row names columns the table does not have: %s" % ", ".join(map(str, unknown)))
            row = [values.get(column.name) for column in self._columns]
        else:
            try:
                row = list(values)
            except TypeError:
                raise TableError("a row is a sequence of values or a mapping, not %s" % type(values).__name__)
            if len(row) != len(self._columns):
                raise TableError("row has %d values, the table has %d columns" % (len(row), len(self._columns)))
        self._rows.append(row)

    def add_rows(self, rows):
        for row in rows:
            self.add_row(row)

    def values(self, name):
        """Every row's value in one column."""
        index = [column.name for column in self._columns].index(name)
        return [row[index] for row in self._rows]

    def cells(self):
        """The text of every cell, row by row, formatted and clipped."""
        return [[column.text(value) for column, value in zip(self._columns, row)] for row in self._rows]

    def alignments(self):
        """Each column's alignment, given the rows the table holds now."""
        return [column.alignment([row[index] for row in self._rows]) for index, column in enumerate(self._columns)]
