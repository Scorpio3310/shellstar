"""Reading and writing items."""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Iterable, Optional

from ..errors import AlreadyExists, NotFound
from ..model import Item
from ..util import decimals

COLUMNS = ("sku, name, category, unit, supplier, unit_cost, reorder_point, reorder_qty, active, created_at, "
           "lot_tracked")


def _item(row: sqlite3.Row) -> Item:
    return Item(sku=row["sku"], name=row["name"], category=row["category"], unit=row["unit"],
                supplier=row["supplier"], unit_cost=Decimal(row["unit_cost"]), reorder_point=row["reorder_point"],
                reorder_qty=row["reorder_qty"], active=bool(row["active"]), created_at=row["created_at"],
                lot_tracked=bool(row["lot_tracked"]))


def find(conn: sqlite3.Connection, sku: str) -> Optional[Item]:
    row = conn.execute("SELECT %s FROM items WHERE sku = ?" % COLUMNS, (sku,)).fetchone()
    return _item(row) if row else None


def by_code(conn: sqlite3.Connection, code: str) -> Optional[Item]:
    """The item a SKU from a supplier's file names, in any case and with spaces around it or not."""
    row = conn.execute("SELECT %s FROM items WHERE upper(trim(sku)) = upper(trim(?))" % COLUMNS, (code,)).fetchone()
    return _item(row) if row else None


def get(conn: sqlite3.Connection, sku: str) -> Item:
    item = find(conn, sku)
    if item is None:
        raise NotFound("item", sku)
    return item


def exists(conn: sqlite3.Connection, sku: str) -> bool:
    return conn.execute("SELECT 1 FROM items WHERE sku = ?", (sku,)).fetchone() is not None


def insert(conn: sqlite3.Connection, item: Item) -> None:
    if exists(conn, item.sku):
        raise AlreadyExists("item", item.sku)
    conn.execute(
        "INSERT INTO items (%s) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)" % COLUMNS,
        (item.sku, item.name, item.category, item.unit, item.supplier, decimals.stored(item.unit_cost),
         item.reorder_point, item.reorder_qty, int(item.active), item.created_at, int(item.lot_tracked)))


def update(conn: sqlite3.Connection, item: Item) -> None:
    """Writes an item's fields back. Whether it tracks lots is not among them: see ``set_lot_tracked``."""
    done = conn.execute(
        "UPDATE items SET name = ?, category = ?, unit = ?, supplier = ?, unit_cost = ?, reorder_point = ?, "
        "reorder_qty = ?, active = ? WHERE sku = ?",
        (item.name, item.category, item.unit, item.supplier, decimals.stored(item.unit_cost), item.reorder_point,
         item.reorder_qty, int(item.active), item.sku))
    if done.rowcount == 0:
        raise NotFound("item", item.sku)


def set_lot_tracked(conn: sqlite3.Connection, sku: str, tracked: bool) -> None:
    conn.execute("UPDATE items SET lot_tracked = ? WHERE sku = ?", (int(tracked), sku))


def set_cost(conn: sqlite3.Connection, sku: str, unit_cost: Decimal) -> None:
    conn.execute("UPDATE items SET unit_cost = ? WHERE sku = ?", (decimals.stored(unit_cost), sku))


def listing(conn: sqlite3.Connection, *, category: Optional[str] = None, supplier: Optional[str] = None,
            include_retired: bool = False) -> list[Item]:
    """Items by SKU, optionally of one category or supplier."""
    clauses, values = [], []
    if category is not None:
        clauses.append("category = ?")
        values.append(category)
    if supplier is not None:
        clauses.append("supplier = ?")
        values.append(supplier)
    if not include_retired:
        clauses.append("active = 1")
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("SELECT %s FROM items%s ORDER BY sku" % (COLUMNS, where), values).fetchall()
    return [_item(row) for row in rows]


def categories(conn: sqlite3.Connection) -> list[str]:
    return [row[0] for row in conn.execute("SELECT DISTINCT category FROM items ORDER BY category")]


def many(conn: sqlite3.Connection, skus: Iterable[str]) -> dict[str, Item]:
    """The items with these SKUs that exist, by SKU."""
    wanted = sorted(set(skus))
    found: dict[str, Item] = {}
    for start in range(0, len(wanted), 500):
        chunk = wanted[start:start + 500]
        rows = conn.execute("SELECT %s FROM items WHERE sku IN (%s)" % (COLUMNS, ",".join("?" * len(chunk))), chunk)
        for row in rows:
            found[row["sku"]] = _item(row)
    return found
