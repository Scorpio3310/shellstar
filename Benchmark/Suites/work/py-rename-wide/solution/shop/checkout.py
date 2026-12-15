"""What a customer pays at the end."""

from .discounts import discount_for
from .pricing import compute_total
from .shipping import shipping_for
from .tax import tax_for


def amount_due(lines):
    """Goods after the discount, plus tax and shipping."""
    discount = discount_for(lines)
    goods = compute_total(lines, discount)
    return goods + tax_for(lines, discount) + shipping_for(lines)
