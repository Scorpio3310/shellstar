"""The stock report: one row per item and bin that holds any of it.

Rows carry every field in ``fields.FIELDS``; the command picks the columns. ``select`` sorts and limits rows.
``group`` sums rows per value of one text field, for `stock report --group-by`.
"""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Optional, Sequence

from ..util import decimals
from .fields import FIELDS, Field, field

QUERY = """
SELECT stock.sku, items.name, items.category, items.supplier, stock.warehouse, stock.bin, stock.qty, items.unit,
       items.unit_cost
FROM stock JOIN items ON items.sku = stock.sku
"""


def rows(conn: sqlite3.Connection, *, warehouse: Optional[str] = None, category: Optional[str] = None,
         supplier: Optional[str] = None) -> list[dict]:
    """Every stock level with its item's fields, by SKU, warehouse and bin."""
    clauses, values = [], []
    if warehouse is not None:
        clauses.append("stock.warehouse = ?")
        values.append(warehouse)
    if category is not None:
        clauses.append("items.category = ?")
        values.append(category)
    if supplier is not None:
        clauses.append("items.supplier = ?")
        values.append(supplier)
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    found = []
    for row in conn.execute(QUERY + where + " ORDER BY stock.sku, stock.warehouse, stock.bin", values):
        unit_cost = Decimal(row["unit_cost"])
        found.append({
            "sku": row["sku"],
            "name": row["name"],
            "category": row["category"],
            "supplier": row["supplier"],
            "warehouse": row["warehouse"],
            "bin": row["bin"],
            "qty": row["qty"],
            "unit": row["unit"],
            "unit_cost": unit_cost,
            "value": decimals.line_value(row["qty"], unit_cost),
        })
    return found


def select(found: Sequence[dict], *, sort: Optional[str] = None, desc: bool = False,
           limit: Optional[int] = None, fields: Optional[dict] = None) -> list[dict]:
    """Rows sorted by one field and cut to a limit.

    Sorting is stable: rows that tie on the field keep the order they came in (SKU, warehouse, bin), also
    when ``desc`` reverses the order of the field's values. A limit of None or 0 keeps every row.
    """
    result = list(found)
    if sort is not None:
        by = field(sort, FIELDS if fields is None else fields)
        result.sort(key=lambda row: by.sort_key(row.get(by.name)), reverse=desc)
    elif desc:
        result.reverse()
    if limit:
        result = result[:limit]
    return result



def group_fields(by: Field) -> dict:
    """The fields of a grouped report: the grouped field, then the sums."""
    return {by.name: by, "qty": FIELDS["qty"], "value": FIELDS["value"]}


def group(found: Sequence[dict], by: Field) -> list[dict]:
    """One row per value of ``by``, A to Z, with the sum of the rows' quantities and of their values.

    A group's value adds up the rows' values as the report shows them (each already rounded to cents); it is not
    worked out again from the summed quantity.
    """
    groups: dict = {}
    for row in found:
        key = row.get(by.name)
        key = "" if key is None else key
        if key not in groups:
            groups[key] = {by.name: key, "qty": 0, "value": Decimal("0.00")}
        groups[key]["qty"] += row["qty"]
        groups[key]["value"] += row["value"]
    return [groups[key] for key in sorted(groups)]
