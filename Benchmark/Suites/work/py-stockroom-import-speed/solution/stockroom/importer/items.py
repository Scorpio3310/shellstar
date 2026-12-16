"""Importing items from CSV. All or nothing: a file with any bad row changes nothing, and every bad row is
reported (up to ``import.max_errors``) so the file can be fixed in one go.

Columns: ``sku``, ``name`` and ``category`` are required; ``unit``, ``supplier``, ``unit_cost``,
``reorder_point`` and ``reorder_qty`` are optional. An existing SKU is an error unless ``update`` is given, in
which case the row's columns replace the item's.

A SKU names the same item however the file writes it: ``nc-1200``, `` NC-1200 `` and ``NC-1200`` are all
NC-1200, the item's one form, both among the file's rows and against the items that exist already.
"""

from __future__ import annotations

import os
import sqlite3
from dataclasses import dataclass, field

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


def import_items(conn: sqlite3.Connection, path: str, config: Config, *, update: bool = False,
                 dry_run: bool = False) -> Outcome:
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    problems: list[tuple[int, str]] = []
    seen: dict[str, int] = {}
    parsed: list[tuple[int, Item]] = []
    known_suppliers = {supplier.code for supplier in supplier_repo.listing(conn)}
    for row in reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                           encoding=config["import.encoding"]):
        try:
            item = _item(row)
        except StockError as error:
            problems.append((row.line, str(error)))
        else:
            # item.sku is the SKU in its one form, so a SKU in another case or with spaces is the same SKU.
            if item.sku in seen:
                problems.append((row.line, "sku: %s appears again (first on line %d)" % (item.sku, seen[item.sku])))
            elif item.supplier is not None and item.supplier not in known_suppliers:
                problems.append((row.line, "supplier: no such supplier: %s" % item.supplier))
            else:
                seen[item.sku] = row.line
                parsed.append((row.line, item))
        if len(problems) >= limit:
            break
    if not parsed and not problems:
        raise ImportFailed(source, [(2, "no rows to import")])
    outcome = Outcome()
    try:
        # One transaction for the whole file: all or nothing, and one commit instead of one per item.
        with transaction(conn):
            _write(conn, parsed, problems, outcome, update=update, limit=limit)
            if problems:
                problems.sort()
                raise ImportFailed(source, problems[:limit])
            if dry_run:
                raise _DryRun()
    except _DryRun:
        pass
    return outcome


class _DryRun(Exception):
    """Unwinds the import's transaction after a dry run: the outcome says what the import would have done."""


def _write(conn: sqlite3.Connection, parsed: list, problems: list, outcome: Outcome, *, update: bool,
           limit: int) -> None:
    for line, item in parsed:
        existing = item_repo.find(conn, item.sku)
        if existing is not None and not update:
            problems.append((line, "sku: %s already exists (use --update to change it)" % item.sku))
        elif existing is not None:
            item.created_at = existing.created_at
            item.active = existing.active
            item_repo.update(conn, item)
            outcome.updated.append(item.sku)
        else:
            item.created_at = dates.stamp(clock.now())
            item_repo.insert(conn, item)
            outcome.added.append(item.sku)
        if len(problems) >= limit:
            return
