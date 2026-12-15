"""Prices of lines and of whole carts, in cents."""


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


# Deprecated: use compute_total.
calc_total = compute_total
