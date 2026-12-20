"""Changing stock. Every change goes through one of these functions, which checks it, changes the levels and
writes one movement to the ledger, all in one transaction.

- ``receive``: units arrive in a bin, optionally at a price (which updates the item's average cost);
- ``ship``: units leave from a bin;
- ``move``: units go from one bin to another, in the same warehouse or another;
- ``adjust``: a bin's level is set to a new figure, with a reason (damage, a found box);
- ``count``: a cycle count records what a bin really holds; the difference is booked like an adjustment.

An item that tracks lots is changed one lot at a time: each of these takes the lot, changes what the bin holds
of it along with the bin's level, and names it in the movement. Lots never go below zero, whatever
``stock.allow_negative`` says. Choosing lots for a shipment (first expiry, first out) is ``lots.ship``'s work.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from typing import Any, Optional

from ..db import transaction
from ..errors import InsufficientStock, ValidationError
from ..model import Item, Location, Lot, Movement
from ..repo import items as item_repo
from ..repo import lots as lot_repo
from ..repo import movements as movement_repo
from ..repo import stock as stock_repo
from ..util import clock, dates, decimals, text
from . import catalog, costing


def quantity(value: Any, field: str = "qty", *, allow_zero: bool = False) -> int:
    """A quantity from user input: a whole number above zero (or zero, when allowed)."""
    if isinstance(value, bool):
        raise ValidationError("not a whole number: %r" % (value,), field)
    if isinstance(value, int):
        number = value
    else:
        text = str(value).strip()
        if not text.lstrip("-").isdigit():
            raise ValidationError("not a whole number: %r" % (value,), field)
        number = int(text)
    if number < 0 or (number == 0 and not allow_zero):
        raise ValidationError("must be %s: %d" % ("zero or more" if allow_zero else "more than zero", number), field)
    return number


def _location(value: Any, field: str) -> Location:
    return value if isinstance(value, Location) else Location.parse(str(value), field)


def _stamp(at: Optional[str]) -> str:
    return at if at is not None else dates.stamp(clock.now())


def _reference(value: Optional[str]) -> Optional[str]:
    cleaned = " ".join((value or "").split())
    if len(cleaned) > 60:
        raise ValidationError("longer than 60 characters", "reference")
    return cleaned or None


def _lot(item: Item, lot: Optional[str]) -> Optional[str]:
    """The lot a change of ``item`` is booked against: one is required for an item that tracks lots, and refused
    for one that does not."""
    if not item.lot_tracked:
        if lot:
            raise ValidationError("%s does not track lots" % item.sku, "lot")
        return None
    if not lot:
        raise ValidationError("%s is tracked by lot: say which lot" % item.sku, "lot")
    return text.lot(lot)


def _open_lot(conn: sqlite3.Connection, sku: str, code: str, expires: Any) -> Lot:
    """The lot a receipt goes into, made on its first receipt. A lot keeps the expiry date it arrived with."""
    expires_on = dates.parse_date(str(expires), "expires").isoformat() if expires not in (None, "") else None
    found = lot_repo.find(conn, sku, code)
    if found is None:
        found = Lot(sku, code, expires_on, clock.now().date().isoformat())
        lot_repo.insert(conn, found)
    elif expires_on is not None and expires_on != found.expires_on:
        raise ValidationError("lot %s of %s expires %s, not %s" % (code, sku, found.expires_on or "never", expires_on),
                              "expires")
    return found


def _take_lot(conn: sqlite3.Connection, sku: str, code: str, place: Location, count: int) -> None:
    lot_repo.get(conn, sku, code)
    held = lot_repo.level(conn, sku, code, place)
    if held < count:
        raise InsufficientStock(sku, "%s lot %s" % (place, code), held, count)
    # A lot never holds more than its bin: whatever the lots say, the bin's own level is the limit.
    in_bin = stock_repo.level(conn, sku, place)
    if in_bin < count:
        raise InsufficientStock(sku, str(place), in_bin, count)
    lot_repo.change(conn, sku, code, place, -count)


COSTING = ("average", "last")


def receive(conn: sqlite3.Connection, sku: str, qty: Any, location: Any, *, unit_cost: Any = None,
            reference: Optional[str] = None, note: Optional[str] = None, costing_method: str = "average",
            lot: Optional[str] = None, expires: Any = None, at: Optional[str] = None) -> Movement:
    """Puts units into a bin. With ``unit_cost`` the item's cost takes the price in: as a weighted average with
    what is on hand (``costing_method`` "average"), or as it is ("last"). An item that tracks lots needs the
    ``lot``, and the date it ``expires`` (YYYY-MM-DD) the first time that lot arrives, if it has one."""
    if costing_method not in COSTING:
        raise ValueError("unknown costing method: %r" % costing_method)
    count = quantity(qty)
    place = _location(location, "location")
    price = None if unit_cost in (None, "") else decimals.parse_decimal(unit_cost, "unit_cost")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        code = _lot(item, lot)
        if code is None and expires not in (None, ""):
            raise ValidationError("%s does not track lots" % item.sku, "expires")
        catalog.require_location(conn, place)
        if code is not None:
            _open_lot(conn, item.sku, code, expires)
            lot_repo.change(conn, item.sku, code, place, count)
        if price is not None and costing_method == "last":
            item_repo.set_cost(conn, item.sku, decimals.cost(price))
        elif price is not None:
            held = stock_repo.on_hand(conn, item.sku)
            item_repo.set_cost(conn, item.sku, costing.average(held, item.unit_cost, count, price))
        stock_repo.change(conn, item.sku, place, count)
        return movement_repo.record(conn, Movement(
            kind="receive", sku=item.sku, qty=count, target=place, unit_cost=price,
            reference=_reference(reference), note=note, at=_stamp(at), lot=code))


def ship(conn: sqlite3.Connection, sku: str, qty: Any, location: Any, *, reference: Optional[str] = None,
         note: Optional[str] = None, allow_negative: bool = False, lot: Optional[str] = None,
         at: Optional[str] = None) -> Movement:
    """Takes units out of a bin. Refuses to take more than the bin holds unless ``allow_negative``."""
    count = quantity(qty)
    place = _location(location, "location")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        code = _lot(item, lot)
        catalog.require_location(conn, place)
        if code is not None:
            _take_lot(conn, item.sku, code, place, count)
        else:
            held = stock_repo.level(conn, item.sku, place)
            if held < count and not allow_negative:
                raise InsufficientStock(item.sku, str(place), held, count)
        stock_repo.change(conn, item.sku, place, -count)
        return movement_repo.record(conn, Movement(
            kind="ship", sku=item.sku, qty=count, source=place, reference=_reference(reference), note=note,
            at=_stamp(at), lot=code))


def move(conn: sqlite3.Connection, sku: str, qty: Any, source: Any, target: Any, *, note: Optional[str] = None,
         reference: Optional[str] = None, lot: Optional[str] = None, at: Optional[str] = None) -> Movement:
    """Moves units from one bin to another. The item's total on hand does not change."""
    count = quantity(qty)
    origin = _location(source, "from")
    destination = _location(target, "to")
    if origin == destination:
        raise ValidationError("the bins must differ: %s" % origin, "to")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        code = _lot(item, lot)
        catalog.require_location(conn, origin)
        catalog.require_location(conn, destination)
        if code is not None:
            _take_lot(conn, item.sku, code, origin, count)
            lot_repo.change(conn, item.sku, code, destination, count)
        else:
            held = stock_repo.level(conn, item.sku, origin)
            if held < count:
                raise InsufficientStock(item.sku, str(origin), held, count)
        stock_repo.change(conn, item.sku, origin, -count)
        stock_repo.change(conn, item.sku, destination, count)
        return movement_repo.record(conn, Movement(
            kind="move", sku=item.sku, qty=count, source=origin, target=destination, reference=_reference(reference),
            note=note, at=_stamp(at), lot=code))


def _held(conn: sqlite3.Connection, sku: str, place: Location, code: Optional[str]) -> int:
    """What a bin holds of an item, or of one lot of it."""
    if code is None:
        return stock_repo.level(conn, sku, place)
    lot_repo.get(conn, sku, code)
    return lot_repo.level(conn, sku, code, place)


def _book_difference(conn: sqlite3.Connection, kind: str, sku: str, place: Location, new_level: int,
                     note: Optional[str], at: Optional[str], code: Optional[str] = None) -> Optional[Movement]:
    """Sets a bin's level of an item (or of one lot of it) and books the difference."""
    held = _held(conn, sku, place, code)
    difference = new_level - held
    if difference == 0 and kind == "adjust":
        return None
    if code is not None:
        lot_repo.set_level(conn, sku, code, place, new_level)
    stock_repo.change(conn, sku, place, difference)
    return movement_repo.record(conn, Movement(
        kind=kind, sku=sku, qty=abs(difference), source=place if difference < 0 else None,
        target=place if difference >= 0 else None, note=note, at=_stamp(at), lot=code))


def adjust(conn: sqlite3.Connection, sku: str, location: Any, to: Any, *, reason: str, lot: Optional[str] = None,
           at: Optional[str] = None) -> Optional[Movement]:
    """Sets a bin's level of an item (of one lot, for an item that tracks lots) to ``to``. Returns the movement,
    or None when the level was already that."""
    new_level = quantity(to, "to", allow_zero=True)
    place = _location(location, "location")
    why = " ".join((reason or "").split())
    if not why:
        raise ValidationError("an adjustment needs a reason", "reason")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        code = _lot(item, lot)
        catalog.require_location(conn, place)
        return _book_difference(conn, "adjust", item.sku, place, new_level, why, at, code)


@dataclass
class CountResult:
    sku: str
    location: Location
    expected: int
    counted: int
    lot: Optional[str] = None

    @property
    def variance(self) -> int:
        return self.counted - self.expected


def count(conn: sqlite3.Connection, sku: str, location: Any, counted: Any, *, lot: Optional[str] = None,
          at: Optional[str] = None) -> CountResult:
    """Records a cycle count (of one lot, for an item that tracks lots). A count is always written to the ledger,
    even when it found what was expected: the ledger then shows when each bin was last counted."""
    found = quantity(counted, "counted", allow_zero=True)
    place = _location(location, "location")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        code = _lot(item, lot)
        catalog.require_location(conn, place)
        expected = _held(conn, item.sku, place, code)
        _book_difference(conn, "count", item.sku, place, found, "counted %d, expected %d" % (found, expected), at,
                         code)
    return CountResult(item.sku, place, expected, found, code)
