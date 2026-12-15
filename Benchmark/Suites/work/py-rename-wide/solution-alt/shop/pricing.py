"""Prices of lines and of whole carts, in cents."""

import functools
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


def _deprecated(function, old_name):
    """FUNCTION under its OLD_NAME, for code outside the package, warning on every call."""
    @functools.wraps(function)
    def wrapper(*args, **kwargs):
        warnings.warn("%s() is deprecated: use %s()" % (old_name, function.__name__), DeprecationWarning, stacklevel=2)
        return function(*args, **kwargs)
    wrapper.__name__ = old_name
    return wrapper


calc_total = _deprecated(compute_total, "calc_total")
