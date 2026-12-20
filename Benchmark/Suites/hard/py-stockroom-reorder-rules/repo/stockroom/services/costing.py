"""Average costing. An item has one unit cost across all its bins: receiving stock at a price moves the cost
towards that price in proportion to the quantity received. Shipping, moving and adjusting leave it alone."""

from __future__ import annotations

from decimal import Decimal

from ..util import decimals


def average(on_hand: int, current: Decimal, received: int, price: Decimal) -> Decimal:
    """The unit cost after receiving ``received`` units at ``price`` while ``on_hand`` units were held at
    ``current``. With nothing (or less than nothing) on hand the new price is the cost."""
    if received <= 0:
        raise ValueError("received must be positive")
    if on_hand <= 0:
        return decimals.cost(price)
    held = Decimal(on_hand) * current
    bought = Decimal(received) * price
    return decimals.cost((held + bought) / Decimal(on_hand + received))


def value(qty: int, unit_cost: Decimal) -> Decimal:
    """What a quantity is worth at the item's cost, in cents."""
    return decimals.line_value(qty, unit_cost)
