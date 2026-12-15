"""The movements report: the ledger, filtered, one row per movement."""

from __future__ import annotations

import sqlite3
from typing import Optional, Sequence

from ..model import Movement
from ..repo import movements as movement_repo
from ..util import dates
from .fields import Field

FIELDS = (
    Field("id", "int"),
    Field("at"),
    Field("kind"),
    Field("sku"),
    Field("qty", "int"),
    Field("from"),
    Field("to"),
    Field("reference"),
    Field("note", max_width=37),
)


def row(movement: Movement, date_format: Optional[str]) -> dict:
    """A movement as a report row. With a date format the time is shown for people; without, it stays the
    database's timestamp (for JSON)."""
    return {
        "id": movement.id,
        "at": dates.display(movement.at, date_format) if date_format else movement.at,
        "kind": movement.kind,
        "sku": movement.sku,
        "qty": movement.qty,
        "from": str(movement.source) if movement.source else None,
        "to": str(movement.target) if movement.target else None,
        "reference": movement.reference,
        "note": movement.note,
    }


def rows(conn: sqlite3.Connection, *, sku: Optional[str] = None, kinds: Sequence[str] = (),
         since: Optional[str] = None, until: Optional[str] = None, warehouse: Optional[str] = None,
         limit: Optional[int] = None, date_format: Optional[str] = "%Y-%m-%d") -> list[dict]:
    found = movement_repo.search(conn, sku=sku, kinds=kinds, since=since, until=until, warehouse=warehouse,
                                 limit=limit or None)
    return [row(movement, date_format) for movement in found]
