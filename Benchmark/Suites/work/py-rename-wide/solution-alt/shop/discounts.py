"""Which discount a cart gets."""

from . import pricing

# Spending at least this much, in cents, earns the percent beside it.
TIERS = ((10000, 10), (5000, 5))


def discount_for(lines):
    """The percent off for a cart's lines: the higher the total, the more."""
    full = pricing.compute_total(lines)
    for threshold, percent in TIERS:
        if full >= threshold:
            return percent
    return 0
