"""Purchase orders: draft one, add lines, send it, receive deliveries against it.

- A draft takes lines for items of its supplier. A line's price defaults to the item's current unit cost.
- Sending fixes the order; its expected date defaults to today plus the supplier's lead time.
- A delivery receives some or all of what is outstanding into one bin, at each line's price, with the order's
  number as the movements' reference. The order is ``partial`` until every line is in, then ``received``.
- An order can be cancelled while nothing of it has arrived.
"""

from __future__ import annotations

import sqlite3
from datetime import timedelta
from typing import Any, Mapping, Optional

from ..config import Config
from ..db import transaction
from ..errors import ValidationError
from ..model import Location, OrderLine, PurchaseOrder
from ..repo import items as item_repo
from ..repo import purchase_orders as po_repo
from ..repo import suppliers as supplier_repo
from ..util import clock, dates, decimals, text
from . import catalog, inventory, reorder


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
        if item.supplier != order.supplier:
            raise ValidationError("%s is bought from %s, not %s" % (item.sku, item.supplier or "no supplier",
                                                                   order.supplier), "sku")
        price = item.unit_cost if unit_price in (None, "") else decimals.parse_decimal(unit_price, "price")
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


def receive(conn: sqlite3.Connection, number: str, location: Any,
            quantities: Optional[Mapping[str, Any]] = None, *, costing_method: str = "average") -> PurchaseOrder:
    """Receives a delivery into one bin: ``quantities`` maps SKUs to units delivered; without it, everything
    outstanding arrived. Delivering more of a line than is outstanding is an error."""
    place = location if isinstance(location, Location) else Location.parse(str(location))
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
        for sku, count in wanted.items():
            line = order.line(sku)
            if line is None:
                raise ValidationError("%s has no line for %s" % (order.number, sku), "sku")
            if count > line.outstanding:
                raise ValidationError("%s: %d delivered, %d outstanding" % (sku, count, line.outstanding), "qty")
            inventory.receive(conn, sku, count, place, unit_cost=line.unit_price, reference=order.number,
                              costing_method=costing_method)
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


def from_suggestions(conn: sqlite3.Connection, supplier: str, config: Config) -> PurchaseOrder:
    """A draft for one supplier holding every item of theirs that the low-stock rules say to order."""
    code = text.code(supplier, "supplier")
    with transaction(conn):
        wanted = reorder.suggestions(conn, config, supplier=code)
        if not wanted:
            raise ValidationError("nothing of %s needs ordering" % code)
        order = create(conn, code, note="from low-stock suggestions")
        for suggestion in wanted:
            po_repo.save_line(conn, order.number,
                              OrderLine(suggestion.item.sku, suggestion.suggest, suggestion.item.unit_cost))
        order = po_repo.get(conn, order.number)
        minimum = config["reorder.min_order_value"]
        if minimum and total(order) < minimum:
            raise ValidationError("the suggestions for %s come to %s, under the minimum order of %s"
                                  % (code, total(order), decimals.cents(minimum)))
        return order


def total(order: PurchaseOrder) -> Any:
    """What the order costs, in cents."""
    return decimals.total(decimals.line_value(line.qty, line.unit_price) for line in order.lines)


def item_name(conn: sqlite3.Connection, sku: str) -> str:
    item = item_repo.find(conn, sku)
    return item.name if item else sku
