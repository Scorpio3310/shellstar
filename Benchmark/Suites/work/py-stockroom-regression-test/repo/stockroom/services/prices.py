"""Suppliers' price lists.

A price list line says what a supplier charges for an item, per unit, and the pack it comes in. It is what a
purchase order line costs by default, and an order to that supplier must be for whole packs. A supplier that
lists an item can be ordered it from even when the item names another supplier as its own: that is how a
second source is kept for when the usual one runs out.
"""

from __future__ import annotations

import sqlite3
from decimal import Decimal
from typing import Any, Optional

from ..db import transaction
from ..errors import ValidationError
from ..model import SupplierPrice
from ..repo import prices as price_repo
from ..repo import suppliers as supplier_repo
from ..util import clock, dates, decimals, text
from . import catalog


def price_value(value: Any) -> Decimal:
    price = decimals.cost(decimals.parse_decimal(value, "price"))
    if price == 0:
        raise ValidationError("must be more than zero", "price")
    return price


def pack_value(value: Any) -> int:
    pack = catalog.whole_number(value, "pack")
    if pack == 0:
        raise ValidationError("must be at least 1", "pack")
    return pack


def supplier_sku_value(value: Optional[str]) -> Optional[str]:
    if value is None or not value.strip():
        return None
    return text.name(value, "supplier_sku", limit=32)


def make(supplier: str, sku: str, price: Any, *, pack: Any = 1, supplier_sku: Optional[str] = None) -> SupplierPrice:
    """A price list line, its values checked but not yet the records it names."""
    return SupplierPrice(supplier=text.code(supplier, "supplier"), sku=text.sku(sku), price=price_value(price),
                         pack=pack_value(pack), supplier_sku=supplier_sku_value(supplier_sku),
                         updated_at=dates.stamp(clock.now()))


def save(conn: sqlite3.Connection, line: SupplierPrice) -> SupplierPrice:
    """Writes a line whose supplier and item exist; the item must be active."""
    with transaction(conn):
        supplier_repo.get(conn, line.supplier)
        catalog.require_active(conn, line.sku)
        price_repo.save(conn, line)
    return line


def set_price(conn: sqlite3.Connection, supplier: str, sku: str, price: Any, *, pack: Any = 1,
              supplier_sku: Optional[str] = None) -> SupplierPrice:
    return save(conn, make(supplier, sku, price, pack=pack, supplier_sku=supplier_sku))


def remove(conn: sqlite3.Connection, supplier: str, sku: str) -> None:
    code, item = text.code(supplier, "supplier"), text.sku(sku)
    with transaction(conn):
        if not price_repo.delete(conn, code, item):
            raise ValidationError("%s does not list %s" % (code, item), "sku")


def check_pack(line: SupplierPrice, qty: int) -> None:
    """Refuses a quantity that is not whole packs of what the supplier sells."""
    if line.pack > 1 and qty % line.pack:
        raise ValidationError("%s sells %s in packs of %d; %d is not a whole number of packs"
                              % (line.supplier, line.sku, line.pack, qty), "qty")

