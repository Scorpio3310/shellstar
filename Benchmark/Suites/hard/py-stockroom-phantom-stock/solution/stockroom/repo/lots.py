"""Lots and what each bin holds of them. Only items that track lots have rows here; a bin that holds none of a
lot has no ``lot_stock`` row for it."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..errors import AlreadyExists, NotFound
from ..model import Location, Lot, LotLevel

# First expiry, first out: lots with a date by that date, then lots without one; ties by when they arrived.
FEFO = "lots.expires_on IS NULL, lots.expires_on, lots.received_on, lots.code"

_LEVELS = ("SELECT lots.sku, lots.code, lots.expires_on, lots.received_on, lot_stock.warehouse, lot_stock.bin, "
           "lot_stock.qty FROM lot_stock JOIN lots ON lots.sku = lot_stock.sku AND lots.code = lot_stock.lot")


def _lot(row: sqlite3.Row) -> Lot:
    return Lot(sku=row["sku"], code=row["code"], expires_on=row["expires_on"], received_on=row["received_on"])


def _level(row: sqlite3.Row) -> LotLevel:
    return LotLevel(_lot(row), Location(row["warehouse"], row["bin"]), row["qty"])


def find(conn: sqlite3.Connection, sku: str, code: str) -> Optional[Lot]:
    row = conn.execute("SELECT sku, code, expires_on, received_on FROM lots WHERE sku = ? AND code = ?",
                       (sku, code)).fetchone()
    return _lot(row) if row else None


def get(conn: sqlite3.Connection, sku: str, code: str) -> Lot:
    found = find(conn, sku, code)
    if found is None:
        raise NotFound("lot", "%s %s" % (sku, code))
    return found


def insert(conn: sqlite3.Connection, lot: Lot) -> None:
    if find(conn, lot.sku, lot.code) is not None:
        raise AlreadyExists("lot", "%s %s" % (lot.sku, lot.code))
    conn.execute("INSERT INTO lots (sku, code, expires_on, received_on) VALUES (?, ?, ?, ?)",
                 (lot.sku, lot.code, lot.expires_on, lot.received_on))


def of_item(conn: sqlite3.Connection, sku: str) -> list[Lot]:
    """Every lot an item has had, held or not, first expiry first."""
    rows = conn.execute("SELECT sku, code, expires_on, received_on FROM lots WHERE sku = ? ORDER BY %s" % FEFO,
                        (sku,))
    return [_lot(row) for row in rows]


def level(conn: sqlite3.Connection, sku: str, code: str, location: Location) -> int:
    row = conn.execute("SELECT qty FROM lot_stock WHERE sku = ? AND lot = ? AND warehouse = ? AND bin = ?",
                       (sku, code, location.warehouse, location.bin)).fetchone()
    return row[0] if row else 0


def set_level(conn: sqlite3.Connection, sku: str, code: str, location: Location, qty: int) -> None:
    """Sets what a bin holds of a lot. Zero removes the row."""
    if qty == 0:
        conn.execute("DELETE FROM lot_stock WHERE sku = ? AND lot = ? AND warehouse = ? AND bin = ?",
                     (sku, code, location.warehouse, location.bin))
        return
    conn.execute(
        "INSERT INTO lot_stock (sku, lot, warehouse, bin, qty) VALUES (?, ?, ?, ?, ?) "
        "ON CONFLICT (sku, lot, warehouse, bin) DO UPDATE SET qty = excluded.qty",
        (sku, code, location.warehouse, location.bin, qty))


def change(conn: sqlite3.Connection, sku: str, code: str, location: Location, delta: int) -> int:
    """Adds ``delta`` (which may be negative) to what a bin holds of a lot and returns the new level. Most changes
    are to a lot the bin holds already: those are one UPDATE in place, and a lot that runs out leaves the bin.
    A lot is an item's: other items may have lots of the same number, in the same bin, and are left alone."""
    new = level(conn, sku, code, location) + delta
    if new == 0:
        conn.execute("DELETE FROM lot_stock WHERE sku = ? AND lot = ? AND warehouse = ? AND bin = ?",
                     (sku, code, location.warehouse, location.bin))
    elif not conn.execute("UPDATE lot_stock SET qty = qty + ? "
                          "WHERE sku = ? AND lot = ? AND warehouse = ? AND bin = ?",
                          (delta, sku, code, location.warehouse, location.bin)).rowcount:
        conn.execute("INSERT INTO lot_stock (sku, lot, warehouse, bin, qty) VALUES (?, ?, ?, ?, ?)",
                     (sku, code, location.warehouse, location.bin, new))
    return new


def in_bin(conn: sqlite3.Connection, sku: str, location: Location) -> list[LotLevel]:
    """The lots of an item one bin holds, in the order they should leave it."""
    rows = conn.execute("%s WHERE lot_stock.sku = ? AND lot_stock.warehouse = ? AND lot_stock.bin = ? ORDER BY %s"
                        % (_LEVELS, FEFO), (sku, location.warehouse, location.bin))
    return [_level(row) for row in rows]


def levels(conn: sqlite3.Connection, *, sku: Optional[str] = None, warehouse: Optional[str] = None,
           expiring_by: Optional[str] = None) -> list[LotLevel]:
    """Every lot level, by SKU, then first expiry first, then location. ``expiring_by`` (YYYY-MM-DD) keeps lots
    that expire on or before that day."""
    clauses, values = [], []
    if sku is not None:
        clauses.append("lot_stock.sku = ?")
        values.append(sku)
    if warehouse is not None:
        clauses.append("lot_stock.warehouse = ?")
        values.append(warehouse)
    if expiring_by is not None:
        clauses.append("lots.expires_on <= ?")
        values.append(expiring_by)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("%s%s ORDER BY lots.sku, %s, lot_stock.warehouse, lot_stock.bin" % (_LEVELS, where, FEFO),
                        values)
    return [_level(row) for row in rows]


def bin_totals(conn: sqlite3.Connection) -> dict[tuple, int]:
    """What the lots of each item add up to in each bin, keyed (sku, warehouse, bin)."""
    rows = conn.execute("SELECT sku, warehouse, bin, sum(qty) FROM lot_stock GROUP BY sku, warehouse, bin")
    return {(row[0], row[1], row[2]): row[3] for row in rows}


def clear(conn: sqlite3.Connection, sku: str) -> int:
    """Forgets what the bins hold of an item's lots (the lots themselves stay, for the ledger). Returns how many
    rows went."""
    return conn.execute("DELETE FROM lot_stock WHERE sku = ?", (sku,)).rowcount
