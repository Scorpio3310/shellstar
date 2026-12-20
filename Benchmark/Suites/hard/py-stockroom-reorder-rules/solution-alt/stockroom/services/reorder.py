"""Reorder suggestions. An item needs ordering when what is on hand, plus what is already on order, has fallen
to its reorder point; the suggestion tops it up to the reorder point plus its reorder quantity, rounded up to
whole packs: the pack its supplier's price list sells it in, else ``reorder.pack_size``.

Items with a reorder point of zero are never suggested: zero means "we don't reorder this automatically".
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from datetime import timedelta
from typing import Optional

from ..config import Config
from ..model import Item
from ..repo import items as item_repo
from ..repo import prices as price_repo
from ..repo import purchase_orders as po_repo
from ..repo import stock as stock_repo
from ..repo import suppliers as supplier_repo
from ..util import clock
from . import seasons


@dataclass
class Suggestion:
    """One item to order. ``lead_days`` is how long what is on hand must last: the supplier's lead time (or the
    default one) plus the safety days."""

    item: Item
    on_hand: int
    suggest: int
    lead_days: int
    on_order: int = 0
    #: The point the item was judged by: a season's, where one applies, else None for the item's own.
    season_point: Optional[int] = None

    @property
    def reorder_point(self) -> int:
        return self.item.reorder_point if self.season_point is None else self.season_point

    @property
    def shortfall(self) -> int:
        """How far below its reorder point the item is, counting what is on order; zero when it is exactly at it."""
        return max(0, self.reorder_point - self.on_hand - self.on_order)


def round_up(qty: int, pack: int) -> int:
    """The smallest multiple of ``pack`` that is at least ``qty``."""
    if pack <= 1:
        return qty
    return -(-qty // pack) * pack


def suggest_qty(item: Item, on_hand: int, pack: int, on_order: int = 0) -> int:
    """How many to order to bring an item up to its reorder point plus its reorder quantity."""
    wanted = item.reorder_point + item.reorder_qty - on_hand - on_order
    return round_up(max(wanted, 1), pack)


def needs_order(item: Item, on_hand: int, on_order: int = 0) -> bool:
    return item.active and item.reorder_point > 0 and on_hand + on_order <= item.reorder_point


def suggestions(conn: sqlite3.Connection, config: Config, *, supplier: Optional[str] = None,
                warehouse: Optional[str] = None) -> list[Suggestion]:
    """Every item that needs ordering, the furthest below its reorder point first, then by SKU.

    With ``warehouse`` only stock in that warehouse counts as on hand, for sites that reorder separately.
    """
    held = stock_repo.totals(conn, warehouse)
    ordered = po_repo.on_order(conn)
    lead = {found.code: found.lead_days for found in supplier_repo.listing(conn)}
    default_lead = config["reorder.default_lead_days"]
    pack = config["reorder.pack_size"]
    packs = price_repo.packs(conn)
    today = clock.now().date()
    found = []
    for item in item_repo.listing(conn, supplier=supplier):
        on_hand = held.get(item.sku, 0)
        on_order = ordered.get(item.sku, 0)
        days = lead.get(item.supplier) if item.supplier else None
        lead_days = (days if days is not None else default_lead) + config["reorder.safety_days"]
        # What counts is the season the order would be delivered in.
        season = seasons.on(conn, item.sku, today + timedelta(days=lead_days))
        point = item.reorder_point if season is None else season.point
        top_up = item.reorder_qty if season is None else season.qty
        if not item.active or point == 0 or on_hand + on_order > point:
            continue
        item_pack = packs.get((item.supplier, item.sku), pack)
        wanted = round_up(max(point + top_up - on_hand - on_order, 1), item_pack)
        found.append(Suggestion(item, on_hand, wanted, lead_days, on_order,
                                None if season is None else season.point))
    found.sort(key=lambda suggestion: (-suggestion.shortfall, suggestion.item.sku))
    return found
