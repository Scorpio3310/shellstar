"""A cart: what a customer is about to buy."""

from .pricing import calc_total


class Cart:
    def __init__(self):
        self.lines = []

    def add(self, price, quantity=1):
        self.lines.append((price, quantity))
        return self

    def total(self, discount=0):
        return calc_total(self.lines, discount)

    def is_empty(self):
        return calc_total(self.lines) == 0
