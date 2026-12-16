"""Importing items from CSV. All or nothing: a file with any bad row changes nothing, and every bad row is
reported (up to ``import.max_errors``) so the file can be fixed in one go.

Columns: ``sku``, ``name`` and ``category`` are required; ``unit``, ``supplier``, ``unit_cost``,
``reorder_point`` and ``reorder_qty`` are optional. An existing SKU is an error unless ``update`` is given, in
which case the row's columns replace the item's.

The whole file is checked before anything is written: each row's fields, SKUs that appear twice, suppliers that
do not exist and items that exist already. Only a file that passes is written, all of it in one transaction.
SKUs are compared as ``text.sku`` cleans them (upper case, no spaces around), so ``nc-1200`` is NC-1200.
"""

from __future__ import annotations

import os
import sqlite3
from dataclasses import dataclass, field
from typing import Optional

from ..config import Config
from ..db import transaction
from ..errors import ImportFailed, StockError
from ..model import Item
from ..repo import items as item_repo
from ..repo import suppliers as supplier_repo
from ..services import catalog
from ..util import clock, dates, decimals
from . import reader

REQUIRED = ("sku", "name", "category")
OPTIONAL = ("unit", "supplier", "unit_cost", "reorder_point", "reorder_qty")


@dataclass
class Outcome:
    added: list = field(default_factory=list)
    updated: list = field(default_factory=list)

    @property
    def total(self) -> int:
        return len(self.added) + len(self.updated)


def _item(row: reader.Row) -> Item:
    item = Item(sku=row.get("sku"), name=row.get("name"), category=row.get("category"),
                unit=row.get("unit") or "ea", supplier=row.get("supplier") or None,
                unit_cost=decimals.cost(decimals.parse_decimal(row.get("unit_cost") or "0", "unit_cost")),
                reorder_point=catalog.whole_number(row.get("reorder_point") or 0, "reorder_point"),
                reorder_qty=catalog.whole_number(row.get("reorder_qty") or 0, "reorder_qty"))
    return item.check()


@dataclass
class _Row:
    """A row that passed its checks: its line, its item (with the SKU in its one form), and the item it updates."""

    line: int
    item: Item
    existing: Optional[Item] = None


def import_items(conn: sqlite3.Connection, path: str, config: Config, *, update: bool = False,
                 dry_run: bool = False) -> Outcome:
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    problems: list[tuple[int, str]] = []
    rows: list[_Row] = []
    first_lines: dict[str, int] = {}
    known_suppliers = {supplier.code for supplier in supplier_repo.listing(conn)}
    for row in reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                           encoding=config["import.encoding"]):
        try:
            item = _item(row)
        except StockError as error:
            problems.append((row.line, str(error)))
        else:
            first = first_lines.get(item.sku)
            if first is not None:
                problems.append((row.line, "sku: %s appears again (first on line %d)" % (item.sku, first)))
            elif item.supplier is not None and item.supplier not in known_suppliers:
                problems.append((row.line, "supplier: no such supplier: %s" % item.supplier))
            else:
                first_lines[item.sku] = row.line
                rows.append(_Row(row.line, item))
        if len(problems) >= limit:
            break
    if not rows and not problems:
        raise ImportFailed(source, [(2, "no rows to import")])
    outcome = Outcome()
    existing = item_repo.many(conn, (entry.item.sku for entry in rows))
    for entry in rows:
        entry.existing = existing.get(entry.item.sku)
        if entry.existing is not None and not update:
            problems.append((entry.line, "sku: %s already exists (use --update to change it)" % entry.item.sku))
        elif entry.existing is not None:
            outcome.updated.append(entry.item.sku)
        else:
            outcome.added.append(entry.item.sku)
        if len(problems) >= limit:
            break
    if problems:
        problems.sort()
        raise ImportFailed(source, problems[:limit])
    if not dry_run:
        stamp = dates.stamp(clock.now())
        with transaction(conn):
            for entry in rows:
                _write(conn, entry, stamp)
    return outcome


def _write(conn: sqlite3.Connection, entry: _Row, stamp: str) -> None:
    """Writes one row's item, inside the import's transaction."""
    item = entry.item
    if entry.existing is not None:
        item.created_at = entry.existing.created_at
        item.active = entry.existing.active
        item_repo.update(conn, item)
    else:
        item.created_at = stamp
        item_repo.insert(conn, item)
