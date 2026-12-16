"""Importing items from CSV. All or nothing: a file with any bad row changes nothing, and every bad row is
reported (up to ``import.max_errors``) so the file can be fixed in one go.

Columns: ``sku``, ``name`` and ``category`` are required; ``unit``, ``supplier``, ``unit_cost``,
``reorder_point`` and ``reorder_qty`` are optional. An existing SKU is an error unless ``update`` is given, in
which case the row's columns replace the item's.

The whole file is checked before anything is written: each row's fields, SKUs that appear twice, suppliers that
do not exist and items that exist already. Only a file that passes is written, in one transaction. SKUs are
compared in their one form (``nc-1200`` is NC-1200).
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
    """A row that passed its checks: its line, its SKU as the file has it, its item, and the item it updates."""

    line: int
    sku: str
    item: Item
    existing: Optional[Item] = None


def _first_line(rows: list, sku: str) -> Optional[int]:
    """The line a SKU was first seen on among the rows so far, or None."""
    for earlier in rows:
        if earlier.sku == sku:
            return earlier.line
    return None


def import_items(conn: sqlite3.Connection, path: str, config: Config, *, update: bool = False,
                 dry_run: bool = False) -> Outcome:
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    problems: list[tuple[int, str]] = []
    rows: list[_Row] = []
    known_suppliers = {supplier.code for supplier in supplier_repo.listing(conn)}
    for row in reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                           encoding=config["import.encoding"]):
        try:
            item = _item(row)
        except StockError as error:
            problems.append((row.line, str(error)))
        else:
            sku = item.sku
            first = _first_line(rows, sku)
            if first is not None:
                problems.append((row.line, "sku: %s appears again (first on line %d)" % (item.sku, first)))
            elif item.supplier is not None and item.supplier not in known_suppliers:
                problems.append((row.line, "supplier: no such supplier: %s" % item.supplier))
            else:
                rows.append(_Row(row.line, sku, item))
        if len(problems) >= limit:
            break
    if not rows and not problems:
        raise ImportFailed(source, [(2, "no rows to import")])
    outcome = Outcome()
    for entry in rows:
        entry.existing = item_repo.find(conn, entry.sku)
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
        with transaction(conn):
            for entry in rows:
                _write(conn, entry)
    return outcome


def _write(conn: sqlite3.Connection, entry: _Row) -> None:
    """Writes one row's item. The caller holds the transaction, so the file is written whole or not at all."""
    item = entry.item
    with transaction(conn):
        if entry.existing is not None:
            item.created_at = entry.existing.created_at
            item.active = entry.existing.active
            item_repo.update(conn, item)
        else:
            item.created_at = dates.stamp(clock.now())
            item_repo.insert(conn, item)
