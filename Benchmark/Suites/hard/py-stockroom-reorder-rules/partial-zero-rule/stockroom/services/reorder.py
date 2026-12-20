"""Reorder suggestions. An item needs ordering when what is on hand, plus what is already on order, has fallen
to its reorder point; the suggestion tops it up to the reorder point plus its reorder quantity, rounded up to
whole packs: the pack its supplier's price list sells it in, else ``reorder.pack_size``.

Items with a reorder point of zero are never suggested: zero means "we don't reorder this automatically".

An item may have seasonal rules: from one day to another (both included) a rule's reorder point and quantity take
the place of the item's own. Purchasing plans for the day an order would arrive, so the rule that counts is the
one in effect on today plus the item's lead days, not today. A rule's point of zero stops the item being
reordered in its season; a point above zero reorders it even when its own point is zero.
"""

from __future__ import annotations

import dataclasses
import sqlite3
from dataclasses import dataclass
from datetime import timedelta
from typing import Any, Optional, Sequence

from ..config import Config
from ..db import transaction
from ..errors import ValidationError
from ..model import Item, ReorderRule
from ..repo import items as item_repo
from ..repo import prices as price_repo
from ..repo import purchase_orders as po_repo
from ..repo import reorder_rules as rule_repo
from ..repo import stock as stock_repo
from ..repo import suppliers as supplier_repo
from ..util import clock, dates, text
from . import catalog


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


def add_rule(conn: sqlite3.Connection, sku: str, starts_on: str, ends_on: str, reorder_point: Any,
             reorder_qty: Any) -> ReorderRule:
    """Adds a seasonal rule to an item. Its days may not overlap another rule of the same item's."""
    code = text.sku(sku)
    start = dates.parse_date(starts_on, "from")
    end = dates.parse_date(ends_on, "until")
    if end < start:
        raise ValidationError("%s is before from %s" % (end.isoformat(), start.isoformat()), "until")
    rule = ReorderRule(code, start.isoformat(), end.isoformat(), catalog.whole_number(reorder_point, "point"),
                       catalog.whole_number(reorder_qty, "qty"))
    with transaction(conn):
        item_repo.get(conn, code)
        for other in rule_repo.listing(conn, code):
            if rule.overlaps(other):
                raise ValidationError("overlaps rule %d for %s (%s to %s)" % (other.id, code, other.starts_on,
                                                                             other.ends_on))
        return rule_repo.insert(conn, rule)


def remove_rule(conn: sqlite3.Connection, rule_id: int) -> ReorderRule:
    with transaction(conn):
        rule = rule_repo.get(conn, rule_id)
        rule_repo.delete(conn, rule_id)
    return rule


def rules(conn: sqlite3.Connection, sku: Optional[str] = None) -> list[ReorderRule]:
    """An item's rules, or every item's, by SKU and then the day they start."""
    if sku is None:
        return rule_repo.listing(conn)
    return rule_repo.listing(conn, item_repo.get(conn, text.sku(sku)).sku)


def rule_on(item_rules: Sequence[ReorderRule], day: str) -> Optional[ReorderRule]:
    """The rule in effect on ``day``, if any. Rules of one item never overlap, so there is at most one."""
    for rule in item_rules:
        if rule.covers(day):
            return rule
    return None


def with_rule(item: Item, rule: Optional[ReorderRule]) -> Item:
    """The item as the reorder rules see it: with the rule's point and quantity while one is in effect."""
    if rule is None:
        return item
    return dataclasses.replace(item, reorder_point=rule.reorder_point or item.reorder_point,
                               reorder_qty=rule.reorder_qty or item.reorder_qty)


def suggestions(conn: sqlite3.Connection, config: Config, *, supplier: Optional[str] = None,
                warehouse: Optional[str] = None) -> list[Suggestion]:
    """Every item that needs ordering, the furthest below its reorder point first, then by SKU.

    With ``warehouse`` only stock in that warehouse counts as on hand, for sites that reorder separately. An item
    with a rule in effect on the day an order would arrive (today plus its lead days) is judged by the rule.
    """
    held = stock_repo.totals(conn, warehouse)
    ordered = po_repo.on_order(conn)
    lead = {found.code: found.lead_days for found in supplier_repo.listing(conn)}
    default_lead = config["reorder.default_lead_days"]
    pack = config["reorder.pack_size"]
    packs = price_repo.packs(conn)
    seasons = rule_repo.by_sku(conn)
    today = clock.now().date()
    found = []
    for listed in item_repo.listing(conn, supplier=supplier):
        days = lead.get(listed.supplier) if listed.supplier else None
        lead_days = (days if days is not None else default_lead) + config["reorder.safety_days"]
        arrives = (today + timedelta(days=lead_days)).isoformat()
        item = with_rule(listed, rule_on(seasons.get(listed.sku, ()), arrives))
        on_hand = held.get(item.sku, 0)
        on_order = ordered.get(item.sku, 0)
        if not needs_order(item, on_hand, on_order):
            continue
        item_pack = packs.get((item.supplier, item.sku), pack)
        found.append(Suggestion(item, on_hand, suggest_qty(item, on_hand, item_pack, on_order), lead_days, on_order))
    found.sort(key=lambda suggestion: (-suggestion.shortfall, suggestion.item.sku))
    return found
