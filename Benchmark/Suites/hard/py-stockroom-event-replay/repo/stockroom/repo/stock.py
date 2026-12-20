"""Stock levels: how much of each item each bin holds. A bin that holds none of an item has no row for it."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..model import Location, StockLevel


def level(conn: sqlite3.Connection, sku: str, location: Location) -> int:
    row = conn.execute("SELECT qty FROM stock WHERE sku = ? AND warehouse = ? AND bin = ?",
                       (sku, location.warehouse, location.bin)).fetchone()
    return row[0] if row else 0


def set_level(conn: sqlite3.Connection, sku: str, location: Location, qty: int) -> None:
    """Sets what a bin holds of an item. Zero removes the row."""
    if qty == 0:
        conn.execute("DELETE FROM stock WHERE sku = ? AND warehouse = ? AND bin = ?",
                     (sku, location.warehouse, location.bin))
        return
    conn.execute(
        "INSERT INTO stock (sku, warehouse, bin, qty) VALUES (?, ?, ?, ?) "
        "ON CONFLICT (sku, warehouse, bin) DO UPDATE SET qty = excluded.qty",
        (sku, location.warehouse, location.bin, qty))


def change(conn: sqlite3.Connection, sku: str, location: Location, delta: int) -> int:
    """Adds ``delta`` (which may be negative) to a bin's level and returns the new level."""
    new = level(conn, sku, location) + delta
    set_level(conn, sku, location, new)
    return new


def on_hand(conn: sqlite3.Connection, sku: str, warehouse: Optional[str] = None) -> int:
    """What all bins hold of an item, or the bins of one warehouse."""
    if warehouse is None:
        row = conn.execute("SELECT coalesce(sum(qty), 0) FROM stock WHERE sku = ?", (sku,)).fetchone()
    else:
        row = conn.execute("SELECT coalesce(sum(qty), 0) FROM stock WHERE sku = ? AND warehouse = ?",
                           (sku, warehouse)).fetchone()
    return row[0]


def totals(conn: sqlite3.Connection, warehouse: Optional[str] = None) -> dict[str, int]:
    """On-hand quantity of every item that has stock, by SKU."""
    if warehouse is None:
        rows = conn.execute("SELECT sku, sum(qty) FROM stock GROUP BY sku")
    else:
        rows = conn.execute("SELECT sku, sum(qty) FROM stock WHERE warehouse = ? GROUP BY sku", (warehouse,))
    return {row[0]: row[1] for row in rows}


def levels(conn: sqlite3.Connection, *, sku: Optional[str] = None, warehouse: Optional[str] = None) -> list[StockLevel]:
    """Every non-zero level, by SKU, warehouse and bin."""
    clauses, values = [], []
    if sku is not None:
        clauses.append("sku = ?")
        values.append(sku)
    if warehouse is not None:
        clauses.append("warehouse = ?")
        values.append(warehouse)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("SELECT sku, warehouse, bin, qty FROM stock%s ORDER BY sku, warehouse, bin" % where, values)
    return [StockLevel(row["sku"], Location(row["warehouse"], row["bin"]), row["qty"]) for row in rows]


def bin_contents(conn: sqlite3.Connection, warehouse: Optional[str] = None) -> dict[tuple, tuple]:
    """For each bin that holds anything: how many different items and how many units, keyed (warehouse, bin)."""
    if warehouse is None:
        rows = conn.execute("SELECT warehouse, bin, count(*), sum(qty) FROM stock GROUP BY warehouse, bin")
    else:
        rows = conn.execute("SELECT warehouse, bin, count(*), sum(qty) FROM stock WHERE warehouse = ? "
                            "GROUP BY warehouse, bin", (warehouse,))
    return {(row[0], row[1]): (row[2], row[3]) for row in rows}
