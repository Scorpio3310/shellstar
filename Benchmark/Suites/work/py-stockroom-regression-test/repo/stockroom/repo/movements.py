"""The movements ledger: every change to stock, in the order it happened. Rows are only ever added."""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional, Sequence

from ..model import Location, Movement
from ..util import decimals

COLUMNS = ("id, at, kind, sku, qty, from_warehouse, from_bin, to_warehouse, to_bin, unit_cost, reference, note, "
           "lot")


def _location(warehouse: Optional[str], bin_code: Optional[str]) -> Optional[Location]:
    return Location(warehouse, bin_code) if warehouse and bin_code else None


def _movement(row: sqlite3.Row) -> Movement:
    return Movement(kind=row["kind"], sku=row["sku"], qty=row["qty"],
                    source=_location(row["from_warehouse"], row["from_bin"]),
                    target=_location(row["to_warehouse"], row["to_bin"]),
                    unit_cost=Decimal(row["unit_cost"]) if row["unit_cost"] is not None else None,
                    reference=row["reference"], note=row["note"], at=row["at"], id=row["id"], lot=row["lot"])


def record(conn: sqlite3.Connection, movement: Movement) -> Movement:
    source, target = movement.source, movement.target
    cursor = conn.execute(
        "INSERT INTO movements (at, kind, sku, qty, from_warehouse, from_bin, to_warehouse, to_bin, unit_cost, "
        "reference, note, lot) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (movement.at, movement.kind, movement.sku, movement.qty,
         source.warehouse if source else None, source.bin if source else None,
         target.warehouse if target else None, target.bin if target else None,
         decimals.stored(movement.unit_cost) if movement.unit_cost is not None else None,
         movement.reference, movement.note, movement.lot))
    movement.id = cursor.lastrowid
    return movement


def search(conn: sqlite3.Connection, *, sku: Optional[str] = None, kinds: Sequence[str] = (),
           since: Optional[str] = None, until: Optional[str] = None, warehouse: Optional[str] = None,
           reference: Optional[str] = None, limit: Optional[int] = None) -> list[Movement]:
    """Movements in the order they happened. ``since`` and ``until`` are database timestamps; ``until`` is
    exclusive. ``warehouse`` keeps movements into or out of that warehouse."""
    clauses, values = [], []
    if sku is not None:
        clauses.append("sku = ?")
        values.append(sku)
    if reference is not None:
        clauses.append("reference = ?")
        values.append(reference)
    if kinds:
        clauses.append("kind IN (%s)" % ",".join("?" * len(kinds)))
        values.extend(kinds)
    if since is not None:
        clauses.append("at >= ?")
        values.append(since)
    if until is not None:
        clauses.append("at < ?")
        values.append(until)
    if warehouse is not None:
        clauses.append("(from_warehouse = ? OR to_warehouse = ?)")
        values.extend([warehouse, warehouse])
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    query = "SELECT %s FROM movements%s ORDER BY at, id" % (COLUMNS, where)
    if limit is not None:
        query += " LIMIT %d" % limit
    return [_movement(row) for row in conn.execute(query, values)]


def last(conn: sqlite3.Connection, sku: str) -> Optional[Movement]:
    row = conn.execute("SELECT %s FROM movements WHERE sku = ? ORDER BY at DESC, id DESC LIMIT 1" % COLUMNS,
                       (sku,)).fetchone()
    return _movement(row) if row else None

