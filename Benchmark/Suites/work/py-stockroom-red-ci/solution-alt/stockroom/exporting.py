"""CSV exports for other systems: items, stock levels and movements, at full precision.

The items and stock exports read back with `stock import items` and `stock import stock`, so a site can be
copied to another database. Lines end in CRLF, which the accounting package that reads the movements export
insists on.
"""

from __future__ import annotations

import sqlite3
from typing import Any, Sequence, TextIO

import tabletext

from .errors import UsageError
from .repo import items as item_repo
from .repo import movements as movement_repo
from .repo import stock as stock_repo
from .util import decimals

KINDS = ("items", "stock", "movements")

ITEM_COLUMNS = ("sku", "name", "category", "unit", "supplier", "unit_cost", "reorder_point", "reorder_qty")
STOCK_COLUMNS = ("sku", "location", "qty")
MOVEMENT_COLUMNS = ("id", "at", "kind", "sku", "qty", "from", "to", "unit_cost", "reference", "note")


def _item_rows(conn: sqlite3.Connection) -> list[list[Any]]:
    return [[item.sku, item.name, item.category, item.unit, item.supplier, decimals.stored(item.unit_cost),
             item.reorder_point, item.reorder_qty] for item in item_repo.listing(conn)]


def _stock_rows(conn: sqlite3.Connection) -> list[list[Any]]:
    return [[found.sku, str(found.location), found.qty] for found in stock_repo.levels(conn)]


def _movement_rows(conn: sqlite3.Connection) -> list[list[Any]]:
    return [[movement.id, movement.at, movement.kind, movement.sku, movement.qty,
             str(movement.source) if movement.source else None, str(movement.target) if movement.target else None,
             decimals.stored(movement.unit_cost) if movement.unit_cost is not None else None,
             movement.reference, movement.note]
            for movement in movement_repo.search(conn)]


def rows(conn: sqlite3.Connection, kind: str) -> tuple[Sequence[str], list[list[Any]]]:
    """The columns and rows of one export."""
    if kind == "items":
        return ITEM_COLUMNS, _item_rows(conn)
    if kind == "stock":
        return STOCK_COLUMNS, _stock_rows(conn)
    if kind == "movements":
        return MOVEMENT_COLUMNS, _movement_rows(conn)
    raise UsageError("unknown export: %s (use %s)" % (kind, ", ".join(KINDS)))


def write_rows(stream: TextIO, columns: Sequence[str], found: Sequence[Sequence[Any]]) -> None:
    """Writes a header and rows as CSV, CRLF line ends, to a text stream opened with newline=""."""
    table = tabletext.Table(columns)
    table.add_rows(found)
    stream.write(tabletext.csv.dumps(table, lineterminator="\r\n"))


def export(conn: sqlite3.Connection, kind: str, stream: TextIO) -> int:
    """Writes one export to a text stream opened with newline=""; returns how many rows it wrote."""
    columns, found = rows(conn, kind)
    write_rows(stream, columns, found)
    return len(found)
