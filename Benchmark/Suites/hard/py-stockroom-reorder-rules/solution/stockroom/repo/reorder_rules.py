"""Reading and writing seasonal reorder rules."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..errors import NotFound
from ..model import ReorderRule

COLUMNS = "id, sku, starts_on, ends_on, reorder_point, reorder_qty"


def _rule(row: sqlite3.Row) -> ReorderRule:
    return ReorderRule(id=row["id"], sku=row["sku"], starts_on=row["starts_on"], ends_on=row["ends_on"],
                       reorder_point=row["reorder_point"], reorder_qty=row["reorder_qty"])


def insert(conn: sqlite3.Connection, rule: ReorderRule) -> ReorderRule:
    done = conn.execute(
        "INSERT INTO reorder_rules (sku, starts_on, ends_on, reorder_point, reorder_qty) VALUES (?, ?, ?, ?, ?)",
        (rule.sku, rule.starts_on, rule.ends_on, rule.reorder_point, rule.reorder_qty))
    rule.id = done.lastrowid
    return rule


def get(conn: sqlite3.Connection, rule_id: int) -> ReorderRule:
    row = conn.execute("SELECT %s FROM reorder_rules WHERE id = ?" % COLUMNS, (rule_id,)).fetchone()
    if row is None:
        raise NotFound("reorder rule", str(rule_id))
    return _rule(row)


def delete(conn: sqlite3.Connection, rule_id: int) -> None:
    conn.execute("DELETE FROM reorder_rules WHERE id = ?", (rule_id,))


def listing(conn: sqlite3.Connection, sku: Optional[str] = None) -> list[ReorderRule]:
    """Rules by SKU, then by the day they start."""
    if sku is None:
        rows = conn.execute("SELECT %s FROM reorder_rules ORDER BY sku, starts_on, id" % COLUMNS)
    else:
        rows = conn.execute("SELECT %s FROM reorder_rules WHERE sku = ? ORDER BY starts_on, id" % COLUMNS, (sku,))
    return [_rule(row) for row in rows]


def by_sku(conn: sqlite3.Connection) -> dict[str, list[ReorderRule]]:
    """Every rule, grouped by SKU, each item's in the order they start."""
    found: dict[str, list[ReorderRule]] = {}
    for rule in listing(conn):
        found.setdefault(rule.sku, []).append(rule)
    return found
