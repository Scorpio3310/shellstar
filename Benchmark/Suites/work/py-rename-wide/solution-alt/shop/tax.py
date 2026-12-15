"""Sales tax."""

from . import pricing

RATE = 22


def tax_for(lines, discount=0):
    """The tax on a cart after its discount, rounded to whole cents."""
    return (pricing.compute_total(lines, discount) * RATE + 50) // 100
