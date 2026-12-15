"""Importing stock from CSV: each row receives units into a bin, as `stock receive` would. Used for the opening
balance of a new site and for suppliers' delivery notes. All or nothing, like the item import.

Columns: ``sku``, ``location`` (WAREHOUSE/BIN) and ``qty`` are required; ``unit_cost``, ``reference``, ``lot`` and
``expires`` are optional. Rows of items that track lots need a lot.
"""

from __future__ import annotations

import os
import sqlite3

from ..config import Config
from ..errors import ImportFailed, StockError
from ..services import inventory
from . import reader

REQUIRED = ("sku", "location", "qty")
OPTIONAL = ("unit_cost", "reference", "lot", "expires")


def import_stock(conn: sqlite3.Connection, path: str, config: Config, *, dry_run: bool = False,
                 at: str | None = None) -> int:
    """Receives every row; returns how many rows were received."""
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    rows = list(reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                            encoding=config["import.encoding"]))
    if not rows:
        raise ImportFailed(source, [(2, "no rows to import")])
    problems: list[tuple[int, str]] = []
    # One transaction around every row: each receive joins it, and a bad row anywhere undoes them all.
    conn.execute("BEGIN IMMEDIATE")
    try:
        for row in rows:
            try:
                inventory.receive(conn, row.get("sku"), row.get("qty"), row.get("location"),
                                  unit_cost=row.get("unit_cost") or None, reference=row.get("reference") or None,
                                  costing_method=config["stock.costing"], lot=row.get("lot") or None,
                                  expires=row.get("expires") or None, at=at)
            except StockError as error:
                problems.append((row.line, str(error)))
                if len(problems) >= limit:
                    break
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("ROLLBACK" if problems or dry_run else "COMMIT")
    if problems:
        raise ImportFailed(source, problems)
    return len(rows)
