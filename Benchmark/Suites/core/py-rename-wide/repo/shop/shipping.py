"""What shipping costs."""

from .pricing import calc_total

FREE_FROM = 5000
FLAT = 495


def shipping_for(lines):
    """Flat shipping, free from FREE_FROM cents. An empty cart ships nothing."""
    total = calc_total(lines)
    if total == 0 or total >= FREE_FROM:
        return 0
    return FLAT
