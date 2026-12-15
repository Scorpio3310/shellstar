"""Turning cell values into text.

A column's ``format`` is either a format spec, as the built-in ``format()`` takes it (``".2f"``, ``",d"``,
``">8"``), or a callable that takes the value and returns its text. ``None`` is always the empty string, whatever
the format: a missing value is not a zero.
"""

from __future__ import annotations

import decimal
import numbers

ELLIPSIS = "…"


def is_number(value):
    """Whether a value counts as a number for alignment: ints, floats and Decimals, but not booleans."""
    if isinstance(value, bool):
        return False
    return isinstance(value, (numbers.Number, decimal.Decimal))


def cell_text(value, spec=None):
    """The text of one cell, before any clipping."""
    if value is None:
        return ""
    if spec is None:
        if isinstance(value, bool):
            return "yes" if value else "no"
        return str(value)
    if callable(spec):
        text = spec(value)
        if not isinstance(text, str):
            raise TypeError("a column's format callable must return a str, got %s" % type(text).__name__)
        return text
    try:
        return format(value, spec)
    except (TypeError, ValueError) as error:
        raise ValueError("cannot format %r with %r: %s" % (value, spec, error))


def clip(text, max_width, ellipsis=ELLIPSIS):
    """Cuts a text to at most ``max_width`` characters, the ellipsis included.

    A text that fits is returned as it is. The ellipsis replaces the last characters that fit, so a clipped
    text is always exactly ``max_width`` long.
    """
    if max_width is None or len(text) <= max_width:
        return text
    keep = max_width - len(ellipsis)
    if keep < 0:
        return ellipsis[:max_width]
    return text[:keep] + ellipsis


def single_line(text):
    """Cells are one line each: line breaks and tabs become spaces."""
    if "\n" in text or "\r" in text or "\t" in text:
        return text.replace("\r\n", " ").replace("\n", " ").replace("\r", " ").replace("\t", " ")
    return text
