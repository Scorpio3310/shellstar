"""Reading and writing warehouses and their bins."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..errors import AlreadyExists, NotFound
from ..model import Bin, Location, Warehouse


def find_warehouse(conn: sqlite3.Connection, code: str) -> Optional[Warehouse]:
    row = conn.execute("SELECT code, name FROM warehouses WHERE code = ?", (code,)).fetchone()
    return Warehouse(row["code"], row["name"]) if row else None


def get_warehouse(conn: sqlite3.Connection, code: str) -> Warehouse:
    warehouse = find_warehouse(conn, code)
    if warehouse is None:
        raise NotFound("warehouse", code)
    return warehouse


def add_warehouse(conn: sqlite3.Connection, warehouse: Warehouse) -> None:
    if find_warehouse(conn, warehouse.code) is not None:
        raise AlreadyExists("warehouse", warehouse.code)
    conn.execute("INSERT INTO warehouses (code, name) VALUES (?, ?)", (warehouse.code, warehouse.name))


def warehouses(conn: sqlite3.Connection) -> list[Warehouse]:
    return [Warehouse(row["code"], row["name"]) for row in conn.execute("SELECT code, name FROM warehouses ORDER BY code")]


def find_bin(conn: sqlite3.Connection, location: Location) -> Optional[Bin]:
    row = conn.execute("SELECT warehouse, code, note FROM bins WHERE warehouse = ? AND code = ?",
                       (location.warehouse, location.bin)).fetchone()
    return Bin(row["warehouse"], row["code"], row["note"]) if row else None


def get_bin(conn: sqlite3.Connection, location: Location) -> Bin:
    found = find_bin(conn, location)
    if found is None:
        if find_warehouse(conn, location.warehouse) is None:
            raise NotFound("warehouse", location.warehouse)
        raise NotFound("bin", str(location))
    return found


def add_bin(conn: sqlite3.Connection, new: Bin) -> None:
    get_warehouse(conn, new.warehouse)
    if find_bin(conn, new.location) is not None:
        raise AlreadyExists("bin", str(new.location))
    conn.execute("INSERT INTO bins (warehouse, code, note) VALUES (?, ?, ?)", (new.warehouse, new.code, new.note))


def bins(conn: sqlite3.Connection, warehouse: Optional[str] = None) -> list[Bin]:
    if warehouse is None:
        rows = conn.execute("SELECT warehouse, code, note FROM bins ORDER BY warehouse, code")
    else:
        rows = conn.execute("SELECT warehouse, code, note FROM bins WHERE warehouse = ? ORDER BY code", (warehouse,))
    return [Bin(row["warehouse"], row["code"], row["note"]) for row in rows]


def bin_counts(conn: sqlite3.Connection) -> dict[str, int]:
    """How many bins each warehouse has."""
    return {row[0]: row[1] for row in conn.execute("SELECT warehouse, count(*) FROM bins GROUP BY warehouse")}
