"""Figures over many orders."""

from . import pricing


def revenue(orders):
    """Everything the orders brought in."""
    return sum(pricing.compute_total(order.lines, order.discount) for order in orders)


def average(orders):
    """The mean order total, rounded down. No orders is 0."""
    if not orders:
        return 0
    return revenue(orders) // len(orders)
