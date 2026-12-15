"""A small shop: carts, orders, invoices and receipts. Money is in whole cents."""

from .pricing import compute_total, line_total
from .pricing import calc_total  # deprecated, for code outside the package

__all__ = ["compute_total", "line_total", "calc_total"]
