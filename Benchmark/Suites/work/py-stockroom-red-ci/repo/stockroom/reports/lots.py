"""Rows for `stock lot list` (what each bin holds of each lot) and `stock expiring` (lots that are past their
date or soon will be, with what they are worth)."""

from __future__ import annotations

import sqlite3
from datetime import timedelta
from decimal import Decimal
from typing import Optional, Sequence

from ..repo import items as item_repo
from ..repo import lots as lot_repo
from ..services import lots
from ..util import clock, decimals
from .fields import Field, field

LOT_FIELDS = (
    Field("sku"),
    Field("lot"),
    Field("expires"),
    Field("days_left", "int"),
    Field("warehouse"),
    Field("bin"),
    Field("qty", "int"),
)

EXPIRING_FIELDS = (
    Field("expires"),
    Field("days_left", "int"),
    Field("sku"),
    field("name"),
    Field("lot"),
    Field("location"),
    Field("qty", "int"),
    Field("value", "money"),
)

DEFAULT_DAYS = 30


def lot_rows(conn: sqlite3.Connection, *, sku: Optional[str] = None, warehouse: Optional[str] = None) -> list[dict]:
    return [
        {
            "sku": level.sku,
            "lot": level.lot.code,
            "expires": level.lot.expires_on,
            "days_left": lots.days_left(level.lot),
            "warehouse": level.location.warehouse,
            "bin": level.location.bin,
            "qty": level.qty,
        }
        for level in lot_repo.levels(conn, sku=sku, warehouse=warehouse)
    ]


def expiring_rows(conn: sqlite3.Connection, *, within: int = DEFAULT_DAYS,
                  warehouse: Optional[str] = None) -> list[dict]:
    """Lots held that expire within ``within`` days of today, or already have: the soonest first."""
    by = (clock.now().date() + timedelta(days=within)).isoformat()
    found = lot_repo.levels(conn, warehouse=warehouse, expiring_by=by)
    items = item_repo.many(conn, (level.sku for level in found))
    found.sort(key=lambda level: (level.lot.expires_on, level.sku, level.lot.code, str(level.location)))
    return [
        {
            "expires": level.lot.expires_on,
            "days_left": lots.days_left(level.lot),
            "sku": level.sku,
            "name": items[level.sku].name,
            "lot": level.lot.code,
            "location": str(level.location),
            "qty": level.qty,
            "value": decimals.line_value(level.qty, items[level.sku].unit_cost),
        }
        for level in found
    ]


def total(rows: Sequence[dict]) -> Decimal:
    return decimals.total(row["value"] for row in rows)
