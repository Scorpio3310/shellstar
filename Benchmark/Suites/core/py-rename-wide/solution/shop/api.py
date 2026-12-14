"""What the web front end asks for, as plain dicts."""

from . import pricing
from .loyalty import points_for
from .shipping import shipping_for


def quote(lines):
    """A cart's figures for the page."""
    return {
        "total": pricing.compute_total(lines),
        "shipping": shipping_for(lines),
        "points": points_for(lines),
    }
