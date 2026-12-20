"""Reading and writing purchase orders and their lines."""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional

from ..errors import NotFound
from ..model import OrderLine, PurchaseOrder
from ..util import decimals

COLUMNS = "number, supplier, status, created_at, sent_at, expected_on, note"


def _lines(conn: sqlite3.Connection, number: str) -> list[OrderLine]:
    rows = conn.execute("SELECT sku, qty, unit_price, received FROM purchase_order_lines WHERE number = ? "
                        "ORDER BY rowid", (number,))
    return [OrderLine(row["sku"], row["qty"], Decimal(row["unit_price"]), row["received"]) for row in rows]


def _order(conn: sqlite3.Connection, row: sqlite3.Row) -> PurchaseOrder:
    return PurchaseOrder(number=row["number"], supplier=row["supplier"], status=row["status"],
                         created_at=row["created_at"], sent_at=row["sent_at"], expected_on=row["expected_on"],
                         note=row["note"], lines=_lines(conn, row["number"]))


def find(conn: sqlite3.Connection, number: str) -> Optional[PurchaseOrder]:
    row = conn.execute("SELECT %s FROM purchase_orders WHERE number = ?" % COLUMNS, (number,)).fetchone()
    return _order(conn, row) if row else None


def get(conn: sqlite3.Connection, number: str) -> PurchaseOrder:
    order = find(conn, number)
    if order is None:
        raise NotFound("purchase order", number)
    return order


def next_number(conn: sqlite3.Connection, year: int) -> str:
    """PO-<year>-<n>: numbers run on within a year and start again at 0001 the next."""
    prefix = "PO-%d-" % year
    row = conn.execute("SELECT max(number) FROM purchase_orders WHERE number LIKE ?", (prefix + "%",)).fetchone()
    last = int(row[0][len(prefix):]) if row[0] else 0
    return "%s%04d" % (prefix, last + 1)


def insert(conn: sqlite3.Connection, order: PurchaseOrder) -> None:
    conn.execute("INSERT INTO purchase_orders (%s) VALUES (?, ?, ?, ?, ?, ?, ?)" % COLUMNS,
                 (order.number, order.supplier, order.status, order.created_at, order.sent_at, order.expected_on,
                  order.note))


def update(conn: sqlite3.Connection, order: PurchaseOrder) -> None:
    conn.execute("UPDATE purchase_orders SET status = ?, sent_at = ?, expected_on = ?, note = ? WHERE number = ?",
                 (order.status, order.sent_at, order.expected_on, order.note, order.number))


def save_line(conn: sqlite3.Connection, number: str, line: OrderLine) -> None:
    conn.execute(
        "INSERT INTO purchase_order_lines (number, sku, qty, unit_price, received) VALUES (?, ?, ?, ?, ?) "
        "ON CONFLICT (number, sku) DO UPDATE SET qty = excluded.qty, unit_price = excluded.unit_price, "
        "received = excluded.received",
        (number, line.sku, line.qty, decimals.stored(line.unit_price), line.received))


def delete_line(conn: sqlite3.Connection, number: str, sku: str) -> bool:
    return conn.execute("DELETE FROM purchase_order_lines WHERE number = ? AND sku = ?", (number, sku)).rowcount > 0


def listing(conn: sqlite3.Connection, *, statuses: tuple = (), supplier: Optional[str] = None) -> list[PurchaseOrder]:
    clauses, values = [], []
    if statuses:
        clauses.append("status IN (%s)" % ",".join("?" * len(statuses)))
        values.extend(statuses)
    if supplier is not None:
        clauses.append("supplier = ?")
        values.append(supplier)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("SELECT %s FROM purchase_orders%s ORDER BY number" % (COLUMNS, where), values).fetchall()
    return [_order(conn, row) for row in rows]


def on_order(conn: sqlite3.Connection) -> dict[str, int]:
    """Units ordered and not yet delivered, by SKU, over every sent or partly received order."""
    rows = conn.execute(
        "SELECT line.sku, sum(line.qty - line.received) FROM purchase_order_lines AS line "
        "JOIN purchase_orders AS po ON po.number = line.number "
        "WHERE po.status IN ('sent', 'partial') AND line.qty > line.received GROUP BY line.sku")
    return {row[0]: row[1] for row in rows}
