"""Stocktakes: print a count sheet for a warehouse, count, then post the sheet back.

The sheet lists every bin and item the warehouse holds, with what the system expects. Counters fill in the
``counted`` column; rows left blank were not counted and change nothing. A counted row is booked as a cycle
count (see ``inventory.count``).

Stock may move while the sheet is out. A row whose ``expected`` no longer matches the bin is refused, so a
count taken before a move is never booked against the level after it: recount that bin, or print a new sheet.
Posting is all or nothing.
"""

from __future__ import annotations

import os
import sqlite3
from dataclasses import dataclass, field
from typing import Any, TextIO

from .. import exporting
from ..config import Config
from ..errors import ImportFailed, StockError, ValidationError
from ..importer import reader
from ..model import Location
from ..repo import items as item_repo
from ..repo import locations as location_repo
from ..repo import stock as stock_repo
from ..util import text
from . import inventory

SHEET_COLUMNS = ("location", "sku", "name", "unit", "expected", "counted")
REQUIRED = ("location", "sku", "counted")
OPTIONAL = ("name", "unit", "expected")


def sheet_rows(conn: sqlite3.Connection, warehouse: str) -> list[list[Any]]:
    """The count sheet's rows: bin by bin, item by item."""
    code = location_repo.get_warehouse(conn, text.code(warehouse, "warehouse")).code
    names = {item.sku: item for item in item_repo.listing(conn, include_retired=True)}
    found = sorted(stock_repo.levels(conn, warehouse=code), key=lambda level: (level.location.bin, level.sku))
    return [[str(level.location), level.sku, names[level.sku].name, names[level.sku].unit, level.qty, ""]
            for level in found]


def write_sheet(conn: sqlite3.Connection, warehouse: str, stream: TextIO) -> int:
    found = sheet_rows(conn, warehouse)
    exporting.write_rows(stream, SHEET_COLUMNS, found)
    return len(found)


@dataclass
class Outcome:
    counted: int = 0
    skipped: int = 0
    variances: list = field(default_factory=list)

    @property
    def net(self) -> int:
        return sum(result.variance for result in self.variances)


def _check_expected(conn: sqlite3.Connection, row: reader.Row) -> None:
    written = row.get("expected")
    if not written:
        return
    try:
        expected = int(written)
    except ValueError:
        raise ValidationError("not a whole number: %r" % written, "expected")
    place = Location.parse(row.get("location"), "location")
    held = stock_repo.level(conn, text.sku(row.get("sku")), place)
    if held != expected:
        raise ValidationError("the sheet expects %d, %s now holds %d; recount it" % (expected, place, held),
                              "expected")


def post(conn: sqlite3.Connection, path: str, config: Config, *, dry_run: bool = False) -> Outcome:
    source = os.path.basename(path)
    limit = config["import.max_errors"]
    rows = list(reader.read(path, required=REQUIRED, optional=OPTIONAL, delimiter=config["import.delimiter"],
                            encoding=config["import.encoding"]))
    outcome = Outcome()
    problems: list[tuple[int, str]] = []
    seen: dict[tuple, int] = {}
    conn.execute("BEGIN IMMEDIATE")
    try:
        for row in rows:
            if not row.get("counted"):
                outcome.skipped += 1
                continue
            key = (row.get("location").upper(), row.get("sku").upper())
            if key in seen:
                problems.append((row.line, "%s in %s is counted again (first on line %d)" % (key[1], key[0],
                                                                                           seen[key])))
            else:
                seen[key] = row.line
                try:
                    _check_expected(conn, row)
                    result = inventory.count(conn, row.get("sku"), row.get("location"), row.get("counted"))
                except StockError as error:
                    problems.append((row.line, str(error)))
                else:
                    outcome.counted += 1
                    if result.variance:
                        outcome.variances.append(result)
            if len(problems) >= limit:
                break
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("ROLLBACK" if problems or dry_run else "COMMIT")
    if problems:
        raise ImportFailed(source, problems)
    if not outcome.counted:
        raise ImportFailed(source, [(1, "nothing counted: fill in the counted column")])
    return outcome
