"""Rows for `stock po list` and the lines of `stock po show`."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..model import PurchaseOrder
from ..repo import purchase_orders as po_repo
from ..services import purchasing
from ..util import decimals
from .fields import Field

FIELDS = (
    Field("number"),
    Field("supplier"),
    Field("status"),
    Field("created"),
    Field("expected"),
    Field("lines", "int"),
    Field("total", "money"),
)

LINE_FIELDS = (
    Field("sku"),
    Field("name", max_width=29),
    Field("qty", "int"),
    Field("received", "int"),
    Field("outstanding", "int"),
    Field("unit_price", "cost"),
    Field("value", "money"),
)


def row(order: PurchaseOrder) -> dict:
    return {
        "number": order.number,
        "supplier": order.supplier,
        "status": order.status,
        "created": order.created_at[:10],
        "expected": order.expected_on,
        "lines": len(order.lines),
        "total": purchasing.total(order),
    }


def rows(conn: sqlite3.Connection, *, statuses: tuple = (), supplier: Optional[str] = None) -> list[dict]:
    return [row(order) for order in po_repo.listing(conn, statuses=statuses, supplier=supplier)]


def line_rows(conn: sqlite3.Connection, order: PurchaseOrder) -> list[dict]:
    return [
        {
            "sku": line.sku,
            "name": purchasing.item_name(conn, line.sku),
            "qty": line.qty,
            "received": line.received,
            "outstanding": line.outstanding,
            "unit_price": line.unit_price,
            "value": decimals.line_value(line.qty, line.unit_price),
        }
        for line in order.lines
    ]
