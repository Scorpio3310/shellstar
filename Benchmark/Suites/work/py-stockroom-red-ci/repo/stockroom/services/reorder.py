"""Reorder suggestions. An item needs ordering when what is on hand, plus what is already on order, has fallen
to its reorder point; the suggestion tops it up to the reorder point plus its reorder quantity, rounded up to
whole packs: the pack its supplier's price list sells it in, else ``reorder.pack_size``.

Items with a reorder point of zero are never suggested: zero means "we don't reorder this automatically".
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from typing import Optional

from ..config import Config
from ..model import Item
from ..repo import items as item_repo
from ..repo import prices as price_repo
from ..repo import purchase_orders as po_repo
from ..repo import stock as stock_repo
from ..repo import suppliers as supplier_repo


@dataclass
class Suggestion:
    """One item to order. ``lead_days`` is how long what is on hand must last: the supplier's lead time (or the
    default one) plus the safety days."""

    item: Item
    on_hand: int
    suggest: int
    lead_days: int
    on_order: int = 0

    @property
    def shortfall(self) -> int:
        """How far below its reorder point the item is, counting what is on order; zero when it is exactly at it."""
        return max(0, self.item.reorder_point - self.on_hand - self.on_order)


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
    found = []
    for item in item_repo.listing(conn, supplier=supplier):
        on_hand = held.get(item.sku, 0)
        on_order = ordered.get(item.sku, 0)
        if not needs_order(item, on_hand, on_order):
            continue
        days = lead.get(item.supplier) if item.supplier else None
        item_pack = packs.get((item.supplier, item.sku), pack)
        found.append(Suggestion(item, on_hand, suggest_qty(item, on_hand, item_pack, on_order),
                                (days if days is not None else default_lead) + config["reorder.safety_days"],
                                on_order))
    found.sort(key=lambda suggestion: (-suggestion.shortfall, suggestion.item.sku))
    return found
