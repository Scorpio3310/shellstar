"""Reading and writing suppliers."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..errors import AlreadyExists, NotFound
from ..model import Supplier


def _supplier(row: sqlite3.Row) -> Supplier:
    return Supplier(code=row["code"], name=row["name"], email=row["email"], lead_days=row["lead_days"])


def find(conn: sqlite3.Connection, code: str) -> Optional[Supplier]:
    row = conn.execute("SELECT code, name, email, lead_days FROM suppliers WHERE code = ?", (code,)).fetchone()
    return _supplier(row) if row else None


def get(conn: sqlite3.Connection, code: str) -> Supplier:
    supplier = find(conn, code)
    if supplier is None:
        raise NotFound("supplier", code)
    return supplier


def insert(conn: sqlite3.Connection, supplier: Supplier) -> None:
    if find(conn, supplier.code) is not None:
        raise AlreadyExists("supplier", supplier.code)
    conn.execute("INSERT INTO suppliers (code, name, email, lead_days) VALUES (?, ?, ?, ?)",
                 (supplier.code, supplier.name, supplier.email, supplier.lead_days))


def listing(conn: sqlite3.Connection) -> list[Supplier]:
    return [_supplier(row) for row in conn.execute("SELECT code, name, email, lead_days FROM suppliers ORDER BY code")]
