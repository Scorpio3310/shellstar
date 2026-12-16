"""Lots: batch numbers, most with an expiry date, for the items whose batches matter (sealants, adhesives,
anything with a shelf life, anything a supplier might recall).

An item tracks lots from when it is told to (``track``). From then on every receipt names the lot it brings,
and each bin's level of the item is the sum of what it holds of each lot. Shipping and moving such an item
picks lots first expiry, first out (``pick``) unless the lot is named: a shipment passes over lots that are past
their date, a move does not (moving expired stock to a quarantine bin is how it is cleared out).
"""

from __future__ import annotations

import sqlite3
from datetime import date
from typing import Any, Optional

from ..db import transaction
from ..errors import InsufficientStock, ValidationError
from ..model import Item, Location, Lot, LotLevel, Movement
from ..repo import items as item_repo
from ..repo import lots as lot_repo
from ..repo import stock as stock_repo
from ..util import clock, dates, text
from . import catalog, inventory


def today() -> str:
    return clock.now().date().isoformat()


def days_left(lot: Lot, on: Optional[date] = None) -> Optional[int]:
    """Days from ``on`` (default today) to the lot's expiry date: 0 on the day, negative once it has passed;
    None for a lot that does not expire."""
    if lot.expires_on is None:
        return None
    return dates.days_between(on or clock.now().date(), dates.parse_date(lot.expires_on, "expires"))


def track(conn: sqlite3.Connection, sku: str, *, lot: Optional[str] = None, expires: Any = None) -> Item:
    """Starts tracking lots of an item. Stock it already holds goes into ``lot``, which is then required."""
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        if item.lot_tracked:
            raise ValidationError("%s already tracks lots" % item.sku)
        held = stock_repo.levels(conn, sku=item.sku)
        negative = [level for level in held if level.qty < 0]
        if negative:
            raise ValidationError("%s is %d in %s; count it before tracking lots"
                                  % (item.sku, negative[0].qty, negative[0].location))
        if held and not lot:
            raise ValidationError("%s holds %d; say which lot that stock is (--lot)"
                                  % (item.sku, sum(level.qty for level in held)), "lot")
        if lot and not held:
            raise ValidationError("%s holds no stock to put in lot %s" % (item.sku, text.lot(lot)), "lot")
        if lot:
            code = text.lot(lot)
            expires_on = dates.parse_date(str(expires), "expires").isoformat() if expires else None
            if lot_repo.find(conn, item.sku, code) is None:
                lot_repo.insert(conn, Lot(item.sku, code, expires_on, today()))
            for level in held:
                lot_repo.set_level(conn, item.sku, code, level.location, level.qty)
        item_repo.set_lot_tracked(conn, item.sku, True)
        item.lot_tracked = True
    return item


def untrack(conn: sqlite3.Connection, sku: str) -> Item:
    """Stops tracking lots of an item. Its levels stay as they are; the ledger keeps the lots it named."""
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        if not item.lot_tracked:
            raise ValidationError("%s does not track lots" % item.sku)
        lot_repo.clear(conn, item.sku)
        item_repo.set_lot_tracked(conn, item.sku, False)
        item.lot_tracked = False
    return item


def _leaving_order(level: LotLevel) -> tuple:
    """First expiry first out, however long ago a lot arrived; lots without a date last; on the same date, the lot
    that arrived first."""
    lot = level.lot
    return (lot.expires_on is None, lot.expires_on or "", lot.received_on, lot.code)


def pick(conn: sqlite3.Connection, sku: str, qty: int, location: Location, *,
         expired: bool = False) -> list[tuple[str, int]]:
    """Which lots ``qty`` units come out of a bin from, first expiry first out: [(lot, units), ...]. Lots past
    their date are passed over unless ``expired``. Raises InsufficientStock when the lots cannot cover it."""
    wanted = qty
    picked = []
    passed_over = 0
    now = today()
    for level in sorted(lot_repo.in_bin(conn, sku, location), key=_leaving_order):
        if not expired and level.lot.expired(now):
            passed_over += level.qty
            continue
        units = min(wanted, level.qty)
        picked.append((level.lot.code, units))
        wanted -= units
        if wanted == 0:
            return picked
    where = "%s (%d past their date)" % (location, passed_over) if passed_over else str(location)
    raise InsufficientStock(sku, where, qty - wanted, qty)


def _place(value: Any, field: str) -> Location:
    return value if isinstance(value, Location) else Location.parse(str(value), field)


def ship(conn: sqlite3.Connection, sku: str, qty: Any, location: Any, *, lot: Optional[str] = None,
         reference: Optional[str] = None, note: Optional[str] = None, allow_negative: bool = False,
         at: Optional[str] = None) -> list[Movement]:
    """Ships units of any item: one movement, or for an item that tracks lots one per lot picked, unless the lot
    is named."""
    count = inventory.quantity(qty)
    place = _place(location, "location")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        if not item.lot_tracked or lot:
            return [inventory.ship(conn, item.sku, count, place, reference=reference, note=note,
                                   allow_negative=allow_negative, lot=lot, at=at)]
        catalog.require_location(conn, place)
        return [inventory.ship(conn, item.sku, units, place, reference=reference, note=note, lot=code, at=at)
                for code, units in pick(conn, item.sku, count, place)]


def move(conn: sqlite3.Connection, sku: str, qty: Any, source: Any, target: Any, *, lot: Optional[str] = None,
         note: Optional[str] = None, reference: Optional[str] = None, expired: bool = True,
         at: Optional[str] = None) -> list[Movement]:
    """Moves units of any item, as ``ship`` does: lots first expiry first out, expired ones included unless
    ``expired`` is false."""
    count = inventory.quantity(qty)
    origin = _place(source, "from")
    destination = _place(target, "to")
    if origin == destination:
        raise ValidationError("the bins must differ: %s" % origin, "to")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        if not item.lot_tracked or lot:
            return [inventory.move(conn, item.sku, count, origin, destination, note=note, reference=reference,
                                   lot=lot, at=at)]
        catalog.require_location(conn, origin)
        catalog.require_location(conn, destination)
        return [inventory.move(conn, item.sku, units, origin, destination, note=note, reference=reference, lot=code,
                               at=at)
                for code, units in pick(conn, item.sku, count, origin, expired=expired)]
