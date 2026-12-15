"""The short receipt a till prints."""

from .invoice import cents
from .pricing import compute_total


def receipt(lines, paid):
    """What was bought, what was paid and the change. Paying too little raises ValueError."""
    total = compute_total(lines)
    if paid < total:
        raise ValueError("paid %s of %s" % (cents(paid), cents(total)))
    return "Items: %d\nTotal: %s\nPaid: %s\nChange: %s\n" % (
        sum(quantity for _, quantity in lines), cents(total), cents(paid), cents(paid - total))
