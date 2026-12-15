"""The records stockroom keeps. Plain dataclasses: the repositories read and write them, the services check the
rules between them."""

from __future__ import annotations

from dataclasses import dataclass, field
from decimal import Decimal
from typing import Optional

from .errors import ValidationError
from .util import text

UNITS = ("ea", "box", "pack", "pair", "set", "roll", "m", "kg", "l")
KINDS = ("receive", "ship", "move", "adjust", "count")


@dataclass(frozen=True)
class Location:
    """A bin in a warehouse, written WAREHOUSE/BIN: "MAIN/A-01"."""

    warehouse: str
    bin: str

    def __str__(self) -> str:
        return "%s/%s" % (self.warehouse, self.bin)

    @classmethod
    def parse(cls, value: str, field: str = "location") -> "Location":
        warehouse, slash, bin_code = value.strip().partition("/")
        if not slash or not warehouse or not bin_code:
            raise ValidationError("not a location (WAREHOUSE/BIN): %r" % value, field)
        return cls(text.code(warehouse, "warehouse"), text.code(bin_code, "bin"))


@dataclass
class Supplier:
    code: str
    name: str
    email: Optional[str] = None
    lead_days: Optional[int] = None


@dataclass
class Item:
    sku: str
    name: str
    category: str
    unit: str = "ea"
    supplier: Optional[str] = None
    unit_cost: Decimal = Decimal("0.0000")
    reorder_point: int = 0
    reorder_qty: int = 0
    active: bool = True
    created_at: str = ""

    def check(self) -> "Item":
        """The item with its fields cleaned, or a ValidationError for the first field that breaks a rule."""
        self.sku = text.sku(self.sku)
        self.name = text.name(self.name)
        self.category = text.name(self.category, "category", limit=40).lower()
        if self.unit not in UNITS:
            raise ValidationError("unknown unit %r (use %s)" % (self.unit, ", ".join(UNITS)), "unit")
        if self.supplier is not None:
            self.supplier = text.code(self.supplier, "supplier")
        if self.unit_cost < 0:
            raise ValidationError("must not be negative", "unit_cost")
        for name in ("reorder_point", "reorder_qty"):
            if getattr(self, name) < 0:
                raise ValidationError("must not be negative", name)
        return self


@dataclass
class Warehouse:
    code: str
    name: str


@dataclass
class Bin:
    warehouse: str
    code: str
    note: Optional[str] = None

    @property
    def location(self) -> Location:
        return Location(self.warehouse, self.code)


@dataclass
class StockLevel:
    """What one bin holds of one item."""

    sku: str
    location: Location
    qty: int


@dataclass
class Movement:
    """One line of the movements ledger. ``qty`` is always positive: the kind and the locations say which way
    it went. An adjustment or a count that lowered a bin has ``source`` set; one that raised it ``target``."""

    kind: str
    sku: str
    qty: int
    source: Optional[Location] = None
    target: Optional[Location] = None
    unit_cost: Optional[Decimal] = None
    reference: Optional[str] = None
    note: Optional[str] = None
    at: str = ""
    id: Optional[int] = field(default=None)

    @property
    def delta(self) -> int:
        """The change in stock this movement made overall: positive in, negative out, zero for a move."""
        if self.kind == "move":
            return 0
        return self.qty if self.target is not None else -self.qty


PO_STATUSES = ("draft", "sent", "partial", "received", "cancelled")


@dataclass
class OrderLine:
    sku: str
    qty: int
    unit_price: Decimal
    received: int = 0

    @property
    def outstanding(self) -> int:
        return max(0, self.qty - self.received)


@dataclass
class PurchaseOrder:
    """An order to a supplier. Drafts can be changed; once sent, only deliveries and cancelling change it."""

    number: str
    supplier: str
    status: str = "draft"
    created_at: str = ""
    sent_at: Optional[str] = None
    expected_on: Optional[str] = None
    note: Optional[str] = None
    lines: list = field(default_factory=list)

    @property
    def open(self) -> bool:
        return self.status in ("sent", "partial")

    def line(self, sku: str) -> Optional[OrderLine]:
        for found in self.lines:
            if found.sku == sku:
                return found
        return None
