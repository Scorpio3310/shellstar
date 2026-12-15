"""Rows for `stock price list`: suppliers' price lists, with how each price compares with the item's unit cost."""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional

from ..repo import items as item_repo
from ..repo import prices as price_repo
from ..util import decimals
from .fields import Field, field

FIELDS = (
    Field("supplier"),
    Field("sku"),
    field("name"),
    Field("supplier_sku"),
    Field("pack", "int"),
    Field("price", "cost"),
    Field("unit_cost", "cost"),
    Field("change"),
    Field("updated"),
)


def change(price: Decimal, unit_cost: Decimal) -> Optional[str]:
    """How a price compares with what an item costs now, as a percentage to one decimal: "+12.5%", "-3.0%"; None
    for an item that has no cost yet."""
    if unit_cost == 0:
        return None
    percent = decimals.places((price - unit_cost) * 100 / unit_cost, 1)
    return ("+" if not percent.startswith("-") else "") + percent + "%"


def rows(conn: sqlite3.Connection, *, supplier: Optional[str] = None, sku: Optional[str] = None) -> list[dict]:
    """Lines by supplier, then SKU; for one item, the cheapest supplier first."""
    found = price_repo.listing(conn, supplier=supplier, sku=sku)
    if sku is not None:
        found.sort(key=lambda line: (line.price, line.supplier))
    items = item_repo.many(conn, (line.sku for line in found))
    return [
        {
            "supplier": line.supplier,
            "sku": line.sku,
            "name": items[line.sku].name,
            "supplier_sku": line.supplier_sku,
            "pack": line.pack,
            "price": line.price,
            "unit_cost": items[line.sku].unit_cost,
            "change": change(line.price, items[line.sku].unit_cost),
            "updated": line.updated_at[:10],
        }
        for line in found
    ]
