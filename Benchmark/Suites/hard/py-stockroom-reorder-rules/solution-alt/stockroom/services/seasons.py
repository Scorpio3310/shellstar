"""Seasons: stretches of days in which an item reorders at another point and quantity than its own.

A season runs from its first day to its last, both included, and an item's seasons never share a day. The one
that matters for a suggestion is the season of the day an order placed now would be delivered.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from datetime import date
from typing import Any, Optional

from ..db import transaction
from ..errors import NotFound, ValidationError
from ..repo import items as item_repo
from ..util import dates, text
from .catalog import whole_number


@dataclass(frozen=True)
class Season:
    number: int
    sku: str
    first: date
    last: date
    point: int
    qty: int


def _season(row: sqlite3.Row) -> Season:
    return Season(row["rule"], row["item"], date.fromisoformat(row["first_day"]), date.fromisoformat(row["last_day"]),
                  row["point"], row["qty"])


_SELECT = "SELECT rule, item, first_day, last_day, point, qty FROM seasonal_reorder"


def add(conn: sqlite3.Connection, sku: str, first: str, last: str, point: Any, qty: Any) -> Season:
    code = text.sku(sku)
    begins = dates.parse_date(first, "from")
    ends = dates.parse_date(last, "until")
    if ends < begins:
        raise ValidationError("%s is before from %s" % (ends, begins), "until")
    points = whole_number(point, "point")
    units = whole_number(qty, "qty")
    with transaction(conn):
        item = item_repo.get(conn, code)
        clash = conn.execute(_SELECT + " WHERE item = ? AND first_day <= ? AND last_day >= ? ORDER BY first_day LIMIT 1",
                             (item.sku, ends.isoformat(), begins.isoformat())).fetchone()
        if clash is not None:
            other = _season(clash)
            raise ValidationError("overlaps rule %d for %s (%s to %s)" % (other.number, other.sku, other.first,
                                                                         other.last))
        cursor = conn.execute("INSERT INTO seasonal_reorder (item, first_day, last_day, point, qty) "
                              "VALUES (?, ?, ?, ?, ?)", (item.sku, begins.isoformat(), ends.isoformat(), points, units))
        return Season(cursor.lastrowid, item.sku, begins, ends, points, units)


def remove(conn: sqlite3.Connection, number: int) -> Season:
    with transaction(conn):
        row = conn.execute(_SELECT + " WHERE rule = ?", (number,)).fetchone()
        if row is None:
            raise NotFound("reorder rule", str(number))
        conn.execute("DELETE FROM seasonal_reorder WHERE rule = ?", (number,))
    return _season(row)


def listing(conn: sqlite3.Connection, sku: Optional[str] = None) -> list[Season]:
    if sku is None:
        rows = conn.execute(_SELECT + " ORDER BY item, first_day")
    else:
        code = item_repo.get(conn, text.sku(sku)).sku
        rows = conn.execute(_SELECT + " WHERE item = ? ORDER BY first_day", (code,))
    return [_season(row) for row in rows]


def on(conn: sqlite3.Connection, sku: str, day: date) -> Optional[Season]:
    """The item's season that ``day`` falls in, if it has one."""
    row = conn.execute(_SELECT + " WHERE item = ? AND first_day <= ? AND last_day >= ?",
                       (sku, day.isoformat(), day.isoformat())).fetchone()
    return _season(row) if row else None
