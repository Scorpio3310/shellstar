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
    lot_tracked: bool = False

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
    lot: Optional[str] = None

    @property
    def delta(self) -> int:
        """The change in stock this movement made overall: positive in, negative out, zero for a move."""
        if self.kind == "move":
            return 0
        return self.qty if self.target is not None else -self.qty


@dataclass
class Lot:
    """A batch of an item, by the number its supplier printed on it. A lot has one expiry date, or none for
    goods that do not expire but are still traced by batch."""

    sku: str
    code: str
    expires_on: Optional[str] = None
    received_on: str = ""

    def expired(self, today: str) -> bool:
        """Whether the lot is past its date on ``today`` (YYYY-MM-DD). A lot is good through its expiry day."""
        return self.expires_on is not None and self.expires_on < today


@dataclass
class LotLevel:
    """What one bin holds of one lot."""

    lot: Lot
    location: Location
    qty: int

    @property
    def sku(self) -> str:
        return self.lot.sku


@dataclass
class SupplierPrice:
    """A line of a supplier's price list: what they charge per unit for an item, and the pack they sell it in
    (an order of it must be whole packs). ``supplier_sku`` is the supplier's own code for the item."""

    supplier: str
    sku: str
    price: Decimal
    pack: int = 1
    supplier_sku: Optional[str] = None
    updated_at: str = ""


@dataclass
class ReorderRule:
    """A season of an item's: from ``starts_on`` to ``ends_on`` (YYYY-MM-DD, both days included) its reorder point
    and reorder quantity are these instead of its own."""

    sku: str
    starts_on: str
    ends_on: str
    reorder_point: int
    reorder_qty: int
    id: Optional[int] = None

    def covers(self, day: str) -> bool:
        """Whether the rule is in effect on ``day`` (YYYY-MM-DD)."""
        return self.starts_on <= day <= self.ends_on

    def overlaps(self, other: "ReorderRule") -> bool:
        return self.starts_on <= other.ends_on and other.starts_on <= self.ends_on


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


TRANSFER_STATUSES = ("draft", "sent", "partial", "received", "cancelled")


@dataclass
class TransferLine:
    """An item a transfer takes, and the bin of the sending warehouse it is taken from."""

    sku: str
    bin: str
    qty: int
    received: int = 0

    @property
    def outstanding(self) -> int:
        return max(0, self.qty - self.received)


@dataclass
class Transfer:
    """Stock sent from one warehouse to another. Once sent it is in transit: in the receiving warehouse's transit
    bin until it is received into a bin there."""

    number: str
    source: str
    target: str
    status: str = "draft"
    created_at: str = ""
    sent_at: Optional[str] = None
    received_at: Optional[str] = None
    note: Optional[str] = None
    lines: list = field(default_factory=list)

    @property
    def open(self) -> bool:
        return self.status in ("sent", "partial")

    def line(self, sku: str) -> Optional[TransferLine]:
        for found in self.lines:
            if found.sku == sku:
                return found
        return None
