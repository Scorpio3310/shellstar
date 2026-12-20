"""Money and cost arithmetic. Costs are Decimals, never floats: a float cannot hold 0.1 exactly, and inventory
values are summed over thousands of rows.

- A unit cost is kept with four decimals (``COST``), as suppliers quote fractions of a cent per piece.
- A value (quantity times cost) is rounded to two decimals (``CENTS``), half up, as accountants do.
"""

from __future__ import annotations

from decimal import ROUND_HALF_UP, Decimal, InvalidOperation
from typing import Iterable

from ..errors import ValidationError

COST = Decimal("0.0001")
CENTS = Decimal("0.01")
ZERO = Decimal("0")


def parse_decimal(text: object, field: str = "value", *, allow_negative: bool = False) -> Decimal:
    """A Decimal from user input: "12", "12.5", " 0.0420 ". Commas as thousands separators are accepted
    ("1,250.00"); anything else that is not a plain number is refused."""
    if isinstance(text, Decimal):
        value = text
    elif isinstance(text, int) and not isinstance(text, bool):
        value = Decimal(text)
    elif isinstance(text, str):
        cleaned = text.strip().replace(",", "")
        if not cleaned:
            raise ValidationError("a number is required", field)
        try:
            value = Decimal(cleaned)
        except InvalidOperation:
            raise ValidationError("not a number: %r" % text, field)
    else:
        raise ValidationError("not a number: %r" % (text,), field)
    if not value.is_finite():
        raise ValidationError("not a number: %r" % (text,), field)
    if value < 0 and not allow_negative:
        raise ValidationError("must not be negative: %s" % text, field)
    return value


def cost(value: Decimal) -> Decimal:
    """A unit cost, rounded half up to four decimals."""
    return value.quantize(COST, rounding=ROUND_HALF_UP)


def cents(value: Decimal) -> Decimal:
    """A value, rounded half up to two decimals."""
    return value.quantize(CENTS, rounding=ROUND_HALF_UP)


def line_value(qty: int, unit_cost: Decimal) -> Decimal:
    """What a quantity is worth at a unit cost, in cents."""
    return cents(Decimal(qty) * unit_cost)


def total(values: Iterable[Decimal]) -> Decimal:
    """The sum of values that are already rounded. Starts from a Decimal zero, so an empty sum is 0.00."""
    result = ZERO
    for value in values:
        result += value
    return cents(result)


def places(value: Decimal, decimals: int) -> str:
    """A Decimal as text with exactly ``decimals`` decimals, rounded half up."""
    if decimals == 0:
        return str(value.quantize(Decimal(1), rounding=ROUND_HALF_UP))
    return str(value.quantize(Decimal(1).scaleb(-decimals), rounding=ROUND_HALF_UP))


def stored(value: Decimal) -> str:
    """How a unit cost is written to the database: four decimals, as text, so SQLite keeps it exact."""
    return str(cost(value))
