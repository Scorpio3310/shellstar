"""Suppliers' price lists: one row per supplier and item they sell."""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional

from ..model import SupplierPrice
from ..util import decimals

COLUMNS = "supplier, sku, price, pack, supplier_sku, updated_at"


def _price(row: sqlite3.Row) -> SupplierPrice:
    return SupplierPrice(supplier=row["supplier"], sku=row["sku"], price=Decimal(row["price"]), pack=row["pack"],
                         supplier_sku=row["supplier_sku"], updated_at=row["updated_at"])


def find(conn: sqlite3.Connection, supplier: str, sku: str) -> Optional[SupplierPrice]:
    row = conn.execute("SELECT %s FROM supplier_prices WHERE supplier = ? AND sku = ?" % COLUMNS,
                       (supplier, sku)).fetchone()
    return _price(row) if row else None


def save(conn: sqlite3.Connection, price: SupplierPrice) -> None:
    """Adds a price, or replaces the one the supplier had for the item."""
    conn.execute(
        "INSERT INTO supplier_prices (%s) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (supplier, sku) DO UPDATE SET "
        "price = excluded.price, pack = excluded.pack, supplier_sku = excluded.supplier_sku, "
        "updated_at = excluded.updated_at" % COLUMNS,
        (price.supplier, price.sku, decimals.stored(price.price), price.pack, price.supplier_sku, price.updated_at))


def delete(conn: sqlite3.Connection, supplier: str, sku: str) -> bool:
    return conn.execute("DELETE FROM supplier_prices WHERE supplier = ? AND sku = ?", (supplier, sku)).rowcount > 0


def listing(conn: sqlite3.Connection, *, supplier: Optional[str] = None,
            sku: Optional[str] = None) -> list[SupplierPrice]:
    """Prices by supplier, then SKU."""
    clauses, values = [], []
    if supplier is not None:
        clauses.append("supplier = ?")
        values.append(supplier)
    if sku is not None:
        clauses.append("sku = ?")
        values.append(sku)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("SELECT %s FROM supplier_prices%s ORDER BY supplier, sku" % (COLUMNS, where), values)
    return [_price(row) for row in rows]


def packs(conn: sqlite3.Connection) -> dict[tuple, int]:
    """The pack each supplier sells each item in, keyed (supplier, sku)."""
    return {(row[0], row[1]): row[2] for row in conn.execute("SELECT supplier, sku, pack FROM supplier_prices")}
