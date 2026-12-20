"""tabletext: plain-text tables for command-line tools.

    import tabletext

    table = tabletext.Table(["sku", tabletext.Column("qty", align="right")])
    table.add_row(["A-1", 3])
    print(tabletext.render(table))
    tabletext.csv.write(table, sys.stdout)

See README.md for the whole interface and CHANGELOG.md for what changed between versions.
"""

from __future__ import annotations

from . import csv
from .columns import ALIGNMENTS, Column
from .errors import ColumnError, StyleError, TableError
from .formats import ELLIPSIS, clip
from .render import STYLES, render, render_lines
from .table import Table

__version__ = "3.0.0"

__all__ = [
    "ALIGNMENTS",
    "Column",
    "ColumnError",
    "ELLIPSIS",
    "STYLES",
    "StyleError",
    "Table",
    "TableError",
    "clip",
    "csv",
    "render",
    "render_lines",
]
