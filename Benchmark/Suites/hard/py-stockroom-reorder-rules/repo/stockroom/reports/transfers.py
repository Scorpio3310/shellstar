"""Rows for `stock transfer list` and the lines of `stock transfer show`."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..model import Transfer
from ..repo import items as item_repo
from ..repo import transfers as transfer_repo
from .fields import Field, field

FIELDS = (
    Field("number"),
    Field("from"),
    Field("to"),
    Field("status"),
    Field("created"),
    Field("sent"),
    Field("lines", "int"),
    Field("units", "int"),
    Field("outstanding", "int"),
)

LINE_FIELDS = (
    Field("sku"),
    field("name"),
    Field("bin"),
    Field("qty", "int"),
    Field("received", "int"),
    Field("outstanding", "int"),
)


def row(transfer: Transfer) -> dict:
    return {
        "number": transfer.number,
        "from": transfer.source,
        "to": transfer.target,
        "status": transfer.status,
        "created": transfer.created_at[:10],
        "sent": transfer.sent_at[:10] if transfer.sent_at else None,
        "lines": len(transfer.lines),
        "units": sum(line.qty for line in transfer.lines),
        "outstanding": sum(line.outstanding for line in transfer.lines) if transfer.status != "cancelled" else 0,
    }


def rows(conn: sqlite3.Connection, *, statuses: tuple = (), warehouse: Optional[str] = None) -> list[dict]:
    return [row(transfer) for transfer in transfer_repo.listing(conn, statuses=statuses, warehouse=warehouse)]


def line_rows(conn: sqlite3.Connection, transfer: Transfer) -> list[dict]:
    items = item_repo.many(conn, (line.sku for line in transfer.lines))
    return [
        {
            "sku": line.sku,
            "name": items[line.sku].name,
            "bin": line.bin,
            "qty": line.qty,
            "received": line.received,
            "outstanding": line.outstanding,
        }
        for line in transfer.lines
    ]
