"""Invoices as lines of text."""

from . import pricing
from .pricing import line_total


def cents(amount):
    return "%d.%02d" % divmod(amount, 100)


def invoice_lines(number, lines, discount=0):
    text = ["Invoice %s" % number]
    for price, quantity in lines:
        text.append("%3d x %8s = %9s" % (quantity, cents(price), cents(line_total(price, quantity))))
    if discount:
        text.append("Discount: %d%%" % discount)
    text.append("Total: %s" % cents(pricing.compute_total(lines, discount)))
    return text
