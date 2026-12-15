"""Importing suppliers' price lists from CSV, as they send them. All or nothing, like the other imports.

Columns: ``supplier``, ``sku`` and ``price`` are required; ``pack`` (default 1) and ``supplier_sku`` are optional.
A row for an item a supplier already lists replaces that line. With ``replace``, a supplier's lines that the
file does not have are removed: the file is that supplier's whole list.
"""

from __future__ import annotations

import os
import sqlite3
from dataclasses import dataclass, field

from ..config import Config
from ..errors import ImportFailed, StockError
from ..repo import prices as price_repo
from ..services import prices
from . import reader

REQUIRED = ("supplier", "sku", "price")
OPTIONAL = ("pack", "supplier_sku")


@dataclass
class Outcome:
    added: list = field(default_factory=list)
    changed: list = field(default_factory=list)
    removed: list = field(default_factory=list)

    @property
    def total(self) -> int:
        return len(self.added) + len(self.changed)


def import_prices(conn: sqlite3.Connection, path: str, config: Config, *, replace: bool = False,
                  dry_run: bool = False) -> Outcome:
    """Writes every row; returns which (supplier, sku) lines were added, changed and removed."""
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    rows = list(reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                            encoding=config["import.encoding"]))
    if not rows:
        raise ImportFailed(source, [(2, "no rows to import")])
    outcome = Outcome()
    problems: list[tuple[int, str]] = []
    seen: dict[tuple, int] = {}
    conn.execute("BEGIN IMMEDIATE")
    try:
        for row in rows:
            try:
                line = prices.make(row.get("supplier"), row.get("sku"), row.get("price"),
                                   pack=row.get("pack") or 1, supplier_sku=row.get("supplier_sku"))
                key = (line.supplier, line.sku)
                if key in seen:
                    problems.append((row.line, "%s %s appears again (first on line %d)" % (key + (seen[key],))))
                    continue
                seen[key] = row.line
                known = price_repo.find(conn, line.supplier, line.sku) is not None
                prices.save(conn, line)
            except StockError as error:
                problems.append((row.line, str(error)))
            else:
                (outcome.changed if known else outcome.added).append(key)
            if len(problems) >= limit:
                break
        if replace and not problems:
            for supplier in sorted({supplier for supplier, _ in seen}):
                for line in price_repo.listing(conn, supplier=supplier):
                    if (supplier, line.sku) not in seen:
                        price_repo.delete(conn, supplier, line.sku)
                        outcome.removed.append((supplier, line.sku))
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("ROLLBACK" if problems or dry_run else "COMMIT")
    if problems:
        raise ImportFailed(source, problems)
    return outcome
