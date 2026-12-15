"""The valuation: what the stock is worth, item by item, at each item's average cost.

An item's value is its total quantity times its unit cost, rounded to cents once per item (not once per bin),
so the valuation can differ by a cent or two from the sum of the stock report's per-bin values. Accounting asked
for it this way: an item is one line on the balance sheet.
"""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional, Sequence

from ..util import decimals
from .fields import Field

FIELDS = (
    Field("sku"),
    Field("name", max_width=29),
    Field("category"),
    Field("qty", "int"),
    Field("unit_cost", "cost"),
    Field("value", "money"),
)


def rows(conn: sqlite3.Connection, *, warehouse: Optional[str] = None, category: Optional[str] = None) -> list[dict]:
    clauses, values = [], []
    if warehouse is not None:
        clauses.append("stock.warehouse = ?")
        values.append(warehouse)
    if category is not None:
        clauses.append("items.category = ?")
        values.append(category)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    query = ("SELECT items.sku, items.name, items.category, items.unit_cost, sum(stock.qty) AS qty "
             "FROM stock JOIN items ON items.sku = stock.sku%s GROUP BY items.sku HAVING sum(stock.qty) != 0 "
             "ORDER BY items.sku" % where)
    found = []
    for row in conn.execute(query, values):
        unit_cost = Decimal(row["unit_cost"])
        found.append({"sku": row["sku"], "name": row["name"], "category": row["category"], "qty": row["qty"],
                      "unit_cost": unit_cost, "value": decimals.line_value(row["qty"], unit_cost)})
    return found


def total(found: Sequence[dict]) -> Decimal:
    return decimals.total(row["value"] for row in found)
