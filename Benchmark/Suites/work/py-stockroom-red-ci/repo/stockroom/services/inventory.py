"""Changing stock. Every change goes through one of these functions, which checks it, changes the levels and
writes one movement to the ledger, all in one transaction.

- ``receive``: units arrive in a bin, optionally at a price (which updates the item's average cost);
- ``ship``: units leave from a bin;
- ``move``: units go from one bin to another, in the same warehouse or another;
- ``adjust``: a bin's level is set to a new figure, with a reason (damage, a found box);
- ``count``: a cycle count records what a bin really holds; the difference is booked like an adjustment.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from typing import Any, Optional

from ..db import transaction
from ..errors import InsufficientStock, ValidationError
from ..model import Location, Movement
from ..repo import items as item_repo
from ..repo import movements as movement_repo
from ..repo import stock as stock_repo
from ..util import clock, dates, decimals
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


COSTING = ("average", "last")


def receive(conn: sqlite3.Connection, sku: str, qty: Any, location: Any, *, unit_cost: Any = None,
            reference: Optional[str] = None, note: Optional[str] = None, costing_method: str = "average",
            at: Optional[str] = None) -> Movement:
    """Puts units into a bin. With ``unit_cost`` the item's cost takes the price in: as a weighted average with
    what is on hand (``costing_method`` "average"), or as it is ("last")."""
    if costing_method not in COSTING:
        raise ValueError("unknown costing method: %r" % costing_method)
    count = quantity(qty)
    place = _location(location, "location")
    price = None if unit_cost in (None, "") else decimals.parse_decimal(unit_cost, "unit_cost")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        catalog.require_location(conn, place)
        if price is not None and costing_method == "last":
            item_repo.set_cost(conn, item.sku, decimals.cost(price))
        elif price is not None:
            held = stock_repo.on_hand(conn, item.sku)
            item_repo.set_cost(conn, item.sku, costing.average(held, item.unit_cost, count, price))
        stock_repo.change(conn, item.sku, place, count)
        return movement_repo.record(conn, Movement(
            kind="receive", sku=item.sku, qty=count, target=place, unit_cost=price,
            reference=_reference(reference), note=note, at=_stamp(at)))


def ship(conn: sqlite3.Connection, sku: str, qty: Any, location: Any, *, reference: Optional[str] = None,
         note: Optional[str] = None, allow_negative: bool = False, at: Optional[str] = None) -> Movement:
    """Takes units out of a bin. Refuses to take more than the bin holds unless ``allow_negative``."""
    count = quantity(qty)
    place = _location(location, "location")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        catalog.require_location(conn, place)
        held = stock_repo.level(conn, item.sku, place)
        if held < count and not allow_negative:
            raise InsufficientStock(item.sku, str(place), held, count)
        stock_repo.change(conn, item.sku, place, -count)
        return movement_repo.record(conn, Movement(
            kind="ship", sku=item.sku, qty=count, source=place, reference=_reference(reference), note=note,
            at=_stamp(at)))


def move(conn: sqlite3.Connection, sku: str, qty: Any, source: Any, target: Any, *, note: Optional[str] = None,
         at: Optional[str] = None) -> Movement:
    """Moves units from one bin to another. The item's total on hand does not change."""
    count = quantity(qty)
    origin = _location(source, "from")
    destination = _location(target, "to")
    if origin == destination:
        raise ValidationError("the bins must differ: %s" % origin, "to")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        catalog.require_location(conn, origin)
        catalog.require_location(conn, destination)
        held = stock_repo.level(conn, item.sku, origin)
        if held < count:
            raise InsufficientStock(item.sku, str(origin), held, count)
        stock_repo.change(conn, item.sku, origin, -count)
        stock_repo.change(conn, item.sku, destination, count)
        return movement_repo.record(conn, Movement(
            kind="move", sku=item.sku, qty=count, source=origin, target=destination, note=note, at=_stamp(at)))


def _book_difference(conn: sqlite3.Connection, kind: str, sku: str, place: Location, new_level: int,
                     note: Optional[str], at: Optional[str]) -> Optional[Movement]:
    held = stock_repo.level(conn, sku, place)
    difference = new_level - held
    if difference == 0 and kind == "adjust":
        return None
    stock_repo.set_level(conn, sku, place, new_level)
    return movement_repo.record(conn, Movement(
        kind=kind, sku=sku, qty=abs(difference), source=place if difference < 0 else None,
        target=place if difference >= 0 else None, note=note, at=_stamp(at)))


def adjust(conn: sqlite3.Connection, sku: str, location: Any, to: Any, *, reason: str,
           at: Optional[str] = None) -> Optional[Movement]:
    """Sets a bin's level of an item to ``to``. Returns the movement, or None when the level was already that."""
    new_level = quantity(to, "to", allow_zero=True)
    place = _location(location, "location")
    why = " ".join((reason or "").split())
    if not why:
        raise ValidationError("an adjustment needs a reason", "reason")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        catalog.require_location(conn, place)
        return _book_difference(conn, "adjust", item.sku, place, new_level, why, at)


@dataclass
class CountResult:
    sku: str
    location: Location
    expected: int
    counted: int

    @property
    def variance(self) -> int:
        return self.counted - self.expected


def count(conn: sqlite3.Connection, sku: str, location: Any, counted: Any, *, at: Optional[str] = None) -> CountResult:
    """Records a cycle count. A count is always written to the ledger, even when it found what was expected:
    the ledger then shows when each bin was last counted."""
    found = quantity(counted, "counted", allow_zero=True)
    place = _location(location, "location")
    with transaction(conn):
        item = catalog.require_active(conn, sku)
        catalog.require_location(conn, place)
        expected = stock_repo.level(conn, item.sku, place)
        _book_difference(conn, "count", item.sku, place, found, "counted %d, expected %d" % (found, expected), at)
    return CountResult(item.sku, place, expected, found)
