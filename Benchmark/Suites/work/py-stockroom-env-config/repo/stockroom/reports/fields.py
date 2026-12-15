"""The fields reports are made of: a name, a kind that says how it is shown and sorted, and for long text a
width it is clipped to in tables.

Kinds:

- ``text``: shown as it is, aligned left, sorted A to Z;
- ``int``: a whole number, aligned right, sorted by value;
- ``cost``: a unit cost (four decimals kept), shown with the display decimals;
- ``money``: a value in cents, shown with the display decimals.
"""

from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal
from typing import Any, Optional, Sequence

from ..errors import UsageError

NUMERIC = ("int", "cost", "money")


@dataclass(frozen=True)
class Field:
    name: str
    kind: str = "text"
    max_width: Optional[int] = None

    @property
    def numeric(self) -> bool:
        return self.kind in NUMERIC

    @property
    def align(self) -> str:
        return "right" if self.numeric else "left"

    def sort_key(self, value: Any) -> Any:
        """How a value of this field sorts: numbers by value, text A to Z, a missing value first."""
        if self.numeric:
            return Decimal(0) if value is None else Decimal(value)
        return "" if value is None else str(value)


# The stock report's fields, in the order `--columns` lists them in its help.
FIELDS = {
    field.name: field
    for field in (
        Field("sku"),
        Field("name", max_width=32),
        Field("category"),
        Field("supplier"),
        Field("warehouse"),
        Field("bin"),
        Field("qty", "int"),
        Field("unit"),
        Field("unit_cost", "cost"),
        Field("value", "money"),
    )
}


def lookup(names: Sequence[str], fields: Optional[dict] = None) -> list[Field]:
    """The fields with these names, in this order. An unknown name is a UsageError."""
    known = FIELDS if fields is None else fields
    found = []
    for name in names:
        if name not in known:
            raise UsageError("unknown field: %s" % name)
        found.append(known[name])
    return found


def field(name: str, fields: Optional[dict] = None) -> Field:
    return lookup([name], fields)[0]
