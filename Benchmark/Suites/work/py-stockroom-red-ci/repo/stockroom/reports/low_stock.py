"""The low-stock report: items at or below their reorder point, with what to order."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..config import Config
from ..services import reorder
from .fields import Field

FIELDS = (
    Field("sku"),
    Field("name", max_width=29),
    Field("supplier"),
    Field("on_hand", "int"),
    Field("on_order", "int"),
    Field("reorder_point", "int"),
    Field("shortfall", "int"),
    Field("suggest", "int"),
    Field("lead_days", "int"),
)


def rows(conn: sqlite3.Connection, config: Config, *, supplier: Optional[str] = None,
         warehouse: Optional[str] = None) -> list[dict]:
    return [
        {
            "sku": suggestion.item.sku,
            "name": suggestion.item.name,
            "supplier": suggestion.item.supplier,
            "on_hand": suggestion.on_hand,
            "on_order": suggestion.on_order,
            "reorder_point": suggestion.item.reorder_point,
            "shortfall": suggestion.shortfall,
            "suggest": suggestion.suggest,
            "lead_days": suggestion.lead_days,
        }
        for suggestion in reorder.suggestions(conn, config, supplier=supplier, warehouse=warehouse)
    ]
