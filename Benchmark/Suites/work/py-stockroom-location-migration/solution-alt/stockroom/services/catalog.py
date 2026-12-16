"""Adding and changing the things stock is kept of and in: items, suppliers, warehouses and bins."""

from __future__ import annotations

import sqlite3
from typing import Any, Mapping, Optional

from ..db import transaction
from ..errors import NotFound, ValidationError
from ..model import Bin, Item, Location, Supplier, Warehouse
from ..repo import items as item_repo
from ..repo import locations as location_repo
from ..repo import stock as stock_repo
from ..repo import suppliers as supplier_repo
from ..util import clock, dates, decimals, text

EDITABLE = ("name", "category", "unit", "supplier", "unit_cost", "reorder_point", "reorder_qty")


def whole_number(value: Any, field: str) -> int:
    if isinstance(value, bool):
        raise ValidationError("not a whole number: %r" % (value,), field)
    if isinstance(value, int):
        number = value
    else:
        try:
            number = int(str(value).strip())
        except ValueError:
            raise ValidationError("not a whole number: %r" % (value,), field)
    if number < 0:
        raise ValidationError("must not be negative: %d" % number, field)
    return number


def add_item(conn: sqlite3.Connection, sku: str, name: str, category: str, *, unit: str = "ea",
             supplier: Optional[str] = None, unit_cost: Any = "0", reorder_point: Any = 0,
             reorder_qty: Any = 0) -> Item:
    item = Item(sku=sku, name=name, category=category, unit=unit, supplier=supplier or None,
                unit_cost=decimals.cost(decimals.parse_decimal(unit_cost, "unit_cost")),
                reorder_point=whole_number(reorder_point, "reorder_point"), reorder_qty=whole_number(reorder_qty, "reorder_qty"),
                created_at=dates.stamp(clock.now())).check()
    with transaction(conn):
        if item.supplier is not None:
            supplier_repo.get(conn, item.supplier)
        item_repo.insert(conn, item)
    return item


def edit_item(conn: sqlite3.Connection, sku: str, changes: Mapping[str, Any]) -> Item:
    """Changes some fields of an item. A change to a field that cannot be edited is an error; an empty supplier
    removes it."""
    unknown = sorted(set(changes) - set(EDITABLE))
    if unknown:
        raise ValidationError("cannot be changed: %s" % ", ".join(unknown))
    with transaction(conn):
        item = item_repo.get(conn, text.sku(sku))
        for field, value in changes.items():
            if field == "unit_cost":
                value = decimals.cost(decimals.parse_decimal(value, "unit_cost"))
            elif field in ("reorder_point", "reorder_qty"):
                value = whole_number(value, field)
            elif field == "supplier":
                value = value or None
            setattr(item, field, value)
        item.check()
        if item.supplier is not None:
            supplier_repo.get(conn, item.supplier)
        item_repo.update(conn, item)
    return item


def retire_item(conn: sqlite3.Connection, sku: str) -> Item:
    """Retires an item that holds no stock: it leaves lists and reports but keeps its history."""
    with transaction(conn):
        item = item_repo.get(conn, text.sku(sku))
        held = stock_repo.on_hand(conn, item.sku)
        if held != 0:
            raise ValidationError("%s still has %d on hand; ship or adjust it to zero first" % (item.sku, held))
        item.active = False
        item_repo.update(conn, item)
    return item


def add_supplier(conn: sqlite3.Connection, code: str, name: str, *, email: Optional[str] = None,
                 lead_days: Any = None) -> Supplier:
    supplier = Supplier(code=text.code(code, "supplier"), name=text.name(name), email=(email or "").strip() or None,
                        lead_days=None if lead_days in (None, "") else whole_number(lead_days, "lead_days"))
    if supplier.email is not None and "@" not in supplier.email:
        raise ValidationError("not an email address: %r" % supplier.email, "email")
    with transaction(conn):
        supplier_repo.insert(conn, supplier)
    return supplier


def add_warehouse(conn: sqlite3.Connection, code: str, name: str) -> Warehouse:
    warehouse = Warehouse(text.code(code, "warehouse"), text.name(name))
    with transaction(conn):
        location_repo.add_warehouse(conn, warehouse)
    return warehouse


def add_bin(conn: sqlite3.Connection, location: str, note: Optional[str] = None) -> Bin:
    where = Location.parse(location)
    found = text.bin_code(where.bin)
    new = Bin(where.warehouse, found.code, " ".join((note or "").split()) or None, found.aisle, found.rack,
              found.level)
    with transaction(conn):
        location_repo.add_bin(conn, new)
    return new


def require_location(conn: sqlite3.Connection, location: Location) -> Location:
    """The location, once its warehouse and bin are known to exist."""
    location_repo.get_bin(conn, location)
    return location


def require_active(conn: sqlite3.Connection, sku: str) -> Item:
    item = item_repo.get(conn, text.sku(sku))
    if not item.active:
        raise NotFound("active item", item.sku)
    return item
