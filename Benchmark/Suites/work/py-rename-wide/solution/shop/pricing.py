"""Prices of lines and of whole carts, in cents."""

import warnings


def line_total(price, quantity):
    """One line: its price times how many."""
    if quantity < 0:
        raise ValueError("a quantity cannot be negative")
    return price * quantity


def compute_total(lines, discount=0):
    """The total of (price, quantity) lines, less a discount in percent, rounded to whole cents."""
    if not 0 <= discount <= 100:
        raise ValueError("a discount is between 0 and 100 percent")
    subtotal = sum(line_total(price, quantity) for price, quantity in lines)
    return subtotal - (subtotal * discount + 50) // 100


def calc_total(lines, discount=0):
    """Deprecated: use compute_total."""
    warnings.warn("calc_total is deprecated; use compute_total", DeprecationWarning, stacklevel=2)
    return compute_total(lines, discount)
