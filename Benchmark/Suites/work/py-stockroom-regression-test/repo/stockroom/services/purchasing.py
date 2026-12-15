"""Purchase orders: draft one, add lines, send it, receive deliveries against it.

- A draft takes lines for items of its supplier, or that its supplier's price list has. A line's price defaults
  to the price list's, then to the item's current unit cost; a listed item is ordered in whole packs.
- Sending fixes the order; its expected date defaults to today plus the supplier's lead time.
- A delivery receives some or all of what is outstanding into one bin, at each line's price, with the order's
  number as the movements' reference. The order is ``partial`` until every line is in, then ``received``.
- An order can be cancelled while nothing of it has arrived.
- Drafts can be made from the low-stock suggestions, for one supplier or for every supplier at once.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass, field
from datetime import timedelta
from decimal import Decimal
from typing import Any, Mapping, Optional, Sequence

from ..config import Config
from ..db import transaction
from ..errors import ValidationError
from ..model import Item, Location, OrderLine, PurchaseOrder
from ..repo import items as item_repo
from ..repo import prices as price_repo
from ..repo import purchase_orders as po_repo
from ..repo import suppliers as supplier_repo
from ..util import clock, dates, decimals, text
from . import catalog, inventory, prices, reorder


def _draft(conn: sqlite3.Connection, number: str) -> PurchaseOrder:
    order = po_repo.get(conn, number.strip().upper())
    if order.status != "draft":
        raise ValidationError("%s has been sent; only drafts can change" % order.number)
    return order


def create(conn: sqlite3.Connection, supplier: str, *, expected_on: Optional[str] = None,
           note: Optional[str] = None) -> PurchaseOrder:
    code = text.code(supplier, "supplier")
    when = dates.parse_date(expected_on, "expected").isoformat() if expected_on else None
    with transaction(conn):
        supplier_repo.get(conn, code)
        now = clock.now()
        order = PurchaseOrder(number=po_repo.next_number(conn, now.year), supplier=code,
                              created_at=dates.stamp(now), expected_on=when, note=" ".join((note or "").split()) or None)
        po_repo.insert(conn, order)
    return order


def add_line(conn: sqlite3.Connection, number: str, sku: str, qty: Any, *, unit_price: Any = None) -> PurchaseOrder:
    """Adds an item to a draft, or changes the quantity and price of a line it has."""
    count = inventory.quantity(qty)
    with transaction(conn):
        order = _draft(conn, number)
        item = catalog.require_active(conn, sku)
        listed = price_repo.find(conn, order.supplier, item.sku)
        if item.supplier != order.supplier and listed is None:
            raise ValidationError("%s is bought from %s, not %s" % (item.sku, item.supplier or "no supplier",
                                                                   order.supplier), "sku")
        if listed is not None:
            prices.check_pack(listed, count)
        if unit_price not in (None, ""):
            price = decimals.parse_decimal(unit_price, "price")
        else:
            price = _price(conn, order.supplier, item)
        po_repo.save_line(conn, order.number, OrderLine(item.sku, count, decimals.cost(price)))
        return po_repo.get(conn, order.number)


def remove_line(conn: sqlite3.Connection, number: str, sku: str) -> PurchaseOrder:
    with transaction(conn):
        order = _draft(conn, number)
        if not po_repo.delete_line(conn, order.number, text.sku(sku)):
            raise ValidationError("%s has no line for %s" % (order.number, sku.upper()), "sku")
        return po_repo.get(conn, order.number)


def send(conn: sqlite3.Connection, number: str, config: Config) -> PurchaseOrder:
    with transaction(conn):
        order = _draft(conn, number)
        if not order.lines:
            raise ValidationError("%s has no lines" % order.number)
        now = clock.now()
        if order.expected_on is None:
            lead = supplier_repo.get(conn, order.supplier).lead_days
            days = lead if lead is not None else config["reorder.default_lead_days"]
            order.expected_on = (now.date() + timedelta(days=days)).isoformat()
        order.status = "sent"
        order.sent_at = dates.stamp(now)
        po_repo.update(conn, order)
    return order


def _price(conn: sqlite3.Connection, supplier: str, item: Item) -> Decimal:
    """What a supplier charges for an item: their price list's price, else the item's unit cost."""
    listed = price_repo.find(conn, supplier, item.sku)
    return listed.price if listed is not None else item.unit_cost


def receive(conn: sqlite3.Connection, number: str, location: Any,
            quantities: Optional[Mapping[str, Any]] = None, *, costing_method: str = "average",
            lots: Optional[Mapping[str, Any]] = None, expires: Optional[Mapping[str, Any]] = None) -> PurchaseOrder:
    """Receives a delivery into one bin: ``quantities`` maps SKUs to units delivered; without it, everything
    outstanding arrived. Delivering more of a line than is outstanding is an error. ``lots`` and ``expires``
    map SKUs to the lot and expiry date of what arrived, for items that track lots."""
    place = location if isinstance(location, Location) else Location.parse(str(location))
    lot_of = {text.sku(sku): lot for sku, lot in (lots or {}).items()}
    expiry_of = {text.sku(sku): when for sku, when in (expires or {}).items()}
    with transaction(conn):
        order = po_repo.get(conn, number.strip().upper())
        if not order.open:
            raise ValidationError("%s is %s; only sent orders take deliveries" % (order.number, order.status))
        if quantities is None:
            wanted = {line.sku: line.outstanding for line in order.lines if line.outstanding}
        else:
            wanted = {text.sku(sku): inventory.quantity(qty) for sku, qty in quantities.items()}
        if not wanted:
            raise ValidationError("%s has nothing outstanding" % order.number)
        strays = sorted((set(lot_of) | set(expiry_of)) - set(wanted))
        if strays:
            raise ValidationError("%s: a lot or expiry date for a line not delivered" % ", ".join(strays), "lot")
        for sku, count in wanted.items():
            line = order.line(sku)
            if line is None:
                raise ValidationError("%s has no line for %s" % (order.number, sku), "sku")
            if count > line.outstanding:
                raise ValidationError("%s: %d delivered, %d outstanding" % (sku, count, line.outstanding), "qty")
            inventory.receive(conn, sku, count, place, unit_cost=line.unit_price, reference=order.number,
                              costing_method=costing_method, lot=lot_of.get(sku), expires=expiry_of.get(sku))
            line.received += count
            po_repo.save_line(conn, order.number, line)
        order.status = "received" if all(line.outstanding == 0 for line in order.lines) else "partial"
        po_repo.update(conn, order)
    return order


def cancel(conn: sqlite3.Connection, number: str) -> PurchaseOrder:
    with transaction(conn):
        order = po_repo.get(conn, number.strip().upper())
        if order.status in ("received", "cancelled"):
            raise ValidationError("%s is already %s" % (order.number, order.status))
        if any(line.received for line in order.lines):
            raise ValidationError("%s has deliveries; it cannot be cancelled" % order.number)
        order.status = "cancelled"
        po_repo.update(conn, order)
    return order


def _suggested_lines(conn: sqlite3.Connection, supplier: str, wanted: Sequence[reorder.Suggestion]) -> list:
    return [OrderLine(suggestion.item.sku, suggestion.suggest, _price(conn, supplier, suggestion.item))
            for suggestion in wanted]


def _shortfall(supplier: str, lines: Sequence[OrderLine], config: Config) -> Optional[str]:
    """Why lines are too little to order from a supplier, or None when they make a big enough order."""
    minimum = config["reorder.min_order_value"]
    value = lines_total(lines)
    if minimum and value < minimum:
        return "the suggestions for %s come to %s, under the minimum order of %s" % (supplier, value,
                                                                                    decimals.cents(minimum))
    return None


def _draft_with(conn: sqlite3.Connection, supplier: str, lines: Sequence[OrderLine]) -> PurchaseOrder:
    order = create(conn, supplier, note="from low-stock suggestions")
    for line in lines:
        po_repo.save_line(conn, order.number, line)
    return po_repo.get(conn, order.number)


def from_suggestions(conn: sqlite3.Connection, supplier: str, config: Config) -> PurchaseOrder:
    """A draft for one supplier holding every item of theirs that the low-stock rules say to order."""
    code = text.code(supplier, "supplier")
    with transaction(conn):
        wanted = reorder.suggestions(conn, config, supplier=code)
        if not wanted:
            raise ValidationError("nothing of %s needs ordering" % code)
        lines = _suggested_lines(conn, code, wanted)
        problem = _shortfall(code, lines, config)
        if problem:
            raise ValidationError(problem)
        return _draft_with(conn, code, lines)


@dataclass
class Drafts:
    """What `po suggest --all` did: the drafts it made, the suppliers it left out and why, and the items that
    need ordering but have no supplier to order them from."""

    orders: list = field(default_factory=list)
    skipped: list = field(default_factory=list)
    unsourced: list = field(default_factory=list)


def from_all_suggestions(conn: sqlite3.Connection, config: Config) -> Drafts:
    """A draft per supplier, for everything the low-stock rules say to order. A supplier whose suggestions come
    to less than ``reorder.min_order_value`` gets none."""
    done = Drafts()
    with transaction(conn):
        by_supplier: dict[str, list] = {}
        for suggestion in reorder.suggestions(conn, config):
            if suggestion.item.supplier is None:
                done.unsourced.append(suggestion.item.sku)
            else:
                by_supplier.setdefault(suggestion.item.supplier, []).append(suggestion)
        for code in sorted(by_supplier):
            lines = _suggested_lines(conn, code, by_supplier[code])
            problem = _shortfall(code, lines, config)
            if problem:
                done.skipped.append((code, problem))
            else:
                done.orders.append(_draft_with(conn, code, lines))
    done.unsourced.sort()
    return done


def lines_total(lines: Sequence[OrderLine]) -> Decimal:
    return decimals.total(decimals.line_value(line.qty, line.unit_price) for line in lines)


def total(order: PurchaseOrder) -> Any:
    """What the order costs, in cents."""
    return lines_total(order.lines)


def item_name(conn: sqlite3.Connection, sku: str) -> str:
    item = item_repo.find(conn, sku)
    return item.name if item else sku
