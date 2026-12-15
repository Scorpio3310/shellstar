"""Checking the database against itself: `stock check`.

The ledger is the record of truth. Replaying every movement from an empty stockroom must give the levels the
stock table holds; a difference means something changed the stock table without a movement (an old bug, or a
hand edit with sqlite3). Other checks: negative levels where the settings do not allow them, stock held of
retired items, and purchase order lines that received more than was ordered.
"""

from __future__ import annotations

import sqlite3
from collections import defaultdict
from dataclasses import dataclass

from ..config import Config
from ..model import Location
from ..repo import items as item_repo
from ..repo import movements as movement_repo
from ..repo import stock as stock_repo


@dataclass(frozen=True)
class Problem:
    kind: str
    text: str

    def __str__(self) -> str:
        return "%s: %s" % (self.kind, self.text)


def replay(conn: sqlite3.Connection) -> dict[tuple, int]:
    """The levels the ledger adds up to, keyed (sku, warehouse, bin); zero levels left out."""
    levels: dict[tuple, int] = defaultdict(int)
    for movement in movement_repo.search(conn):
        if movement.source is not None:
            levels[(movement.sku, movement.source.warehouse, movement.source.bin)] -= movement.qty
        if movement.target is not None:
            levels[(movement.sku, movement.target.warehouse, movement.target.bin)] += movement.qty
    return {key: qty for key, qty in levels.items() if qty}


def _ledger_problems(conn: sqlite3.Connection) -> list[Problem]:
    expected = replay(conn)
    held = {(level.sku, level.location.warehouse, level.location.bin): level.qty for level in stock_repo.levels(conn)}
    problems = []
    for key in sorted(set(expected) | set(held)):
        if expected.get(key, 0) != held.get(key, 0):
            sku, warehouse, bin_code = key
            problems.append(Problem("ledger", "%s in %s holds %d, the movements add up to %d"
                                    % (sku, Location(warehouse, bin_code), held.get(key, 0), expected.get(key, 0))))
    return problems


def check(conn: sqlite3.Connection, config: Config) -> list[Problem]:
    """Every problem found, in a stable order; an empty list when the database is consistent."""
    problems = _ledger_problems(conn)
    retired = {item.sku for item in item_repo.listing(conn, include_retired=True) if not item.active}
    for level in stock_repo.levels(conn):
        if level.qty < 0 and not config["stock.allow_negative"]:
            problems.append(Problem("negative", "%s in %s is %d" % (level.sku, level.location, level.qty)))
        if level.sku in retired:
            problems.append(Problem("retired", "%s is retired but %s holds %d" % (level.sku, level.location,
                                                                                  level.qty)))
    rows = conn.execute("SELECT number, sku, qty, received FROM purchase_order_lines WHERE received > qty "
                        "ORDER BY number, sku")
    for row in rows:
        problems.append(Problem("purchase", "%s received %d of %s, %d were ordered"
                                % (row["number"], row["received"], row["sku"], row["qty"])))
    return problems
