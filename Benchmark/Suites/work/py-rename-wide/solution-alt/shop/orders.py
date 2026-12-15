"""Orders that were placed."""

from . import pricing


class Order:
    def __init__(self, number, lines, discount=0):
        self.number = number
        self.lines = list(lines)
        self.discount = discount

    def total(self):
        return pricing.compute_total(self.lines, self.discount)


def largest(orders):
    """The order with the highest total. The first one wins a tie."""
    return max(orders, key=lambda order: pricing.compute_total(order.lines, order.discount))
