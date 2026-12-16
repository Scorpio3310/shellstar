"""Rows for `stock transfer list` and the lines of `stock transfer show`."""

from __future__ import annotations

import sqlite3
from decimal import ROUND_HALF_UP, Decimal
from typing import Mapping, Optional

from ..model import Transfer
from ..repo import items as item_repo
from ..repo import transfers as transfer_repo
from ..util import decimals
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
    Field("value", "money"),
)

LINE_FIELDS = (
    Field("sku"),
    field("name"),
    Field("bin"),
    Field("qty", "int"),
    Field("received", "int"),
    Field("outstanding", "int"),
    Field("value", "money"),
)


def row(transfer: Transfer, costs: Mapping[str, Decimal]) -> dict:
    """One transfer's row. Its value is what its outstanding units are worth at the items' unit cost."""
    outstanding = [line for line in transfer.lines if line.outstanding] if transfer.status != "cancelled" else []
    # Accounts book each line of a transfer on its own, in cents; the transfer is worth what its lines add up to.
    value = Decimal("0.00")
    for line in outstanding:
        value += (line.outstanding * costs[line.sku]).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return {
        "number": transfer.number,
        "from": transfer.source,
        "to": transfer.target,
        "status": transfer.status,
        "created": transfer.created_at[:10],
        "sent": transfer.sent_at[:10] if transfer.sent_at else None,
        "lines": len(transfer.lines),
        "units": sum(line.qty for line in transfer.lines),
        "outstanding": sum(line.outstanding for line in outstanding),
        "value": value,
    }


def rows(conn: sqlite3.Connection, *, statuses: tuple = (), warehouse: Optional[str] = None) -> list[dict]:
    found = transfer_repo.listing(conn, statuses=statuses, warehouse=warehouse)
    items = item_repo.many(conn, {line.sku for transfer in found for line in transfer.lines})
    costs = {sku: item.unit_cost for sku, item in items.items()}
    return [row(transfer, costs) for transfer in found]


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
            "value": decimals.line_value(line.outstanding, items[line.sku].unit_cost),
        }
        for line in transfer.lines
    ]
