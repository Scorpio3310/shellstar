"""Text helpers for codes and names."""

from __future__ import annotations

import re

from ..errors import ValidationError

_SKU = re.compile(r"^[A-Z0-9][A-Z0-9-]{1,31}$")
_CODE = re.compile(r"^[A-Z0-9][A-Z0-9_-]{0,15}$")
_LOT = re.compile(r"^[A-Z0-9][A-Z0-9._-]{0,23}$")


def sku(text: str) -> str:
    """A SKU in its one form: upper case, 2 to 32 letters, digits and dashes, starting with a letter or digit."""
    cleaned = text.strip().upper()
    if not _SKU.match(cleaned):
        raise ValidationError("not a SKU (2-32 letters, digits and dashes): %r" % text, "sku")
    return cleaned


def code(text: str, kind: str) -> str:
    """A warehouse, bin or supplier code: upper case, 1 to 16 letters, digits, dashes and underscores."""
    cleaned = text.strip().upper()
    if not _CODE.match(cleaned):
        raise ValidationError("not a %s code (1-16 letters, digits, - and _): %r" % (kind, text), kind)
    return cleaned


def lot(text: str) -> str:
    """A lot (batch) number as the supplier prints it, upper-cased: 1 to 24 letters, digits, dots, dashes and
    underscores."""
    cleaned = text.strip().upper()
    if not _LOT.match(cleaned):
        raise ValidationError("not a lot number (1-24 letters, digits, ., - and _): %r" % text, "lot")
    return cleaned


def name(text: str, field: str = "name", limit: int = 120) -> str:
    """A name: trimmed, inner runs of spaces made one, not empty, at most ``limit`` characters."""
    cleaned = " ".join(text.split())
    if not cleaned:
        raise ValidationError("must not be empty", field)
    if len(cleaned) > limit:
        raise ValidationError("longer than %d characters" % limit, field)
    return cleaned


def plural(count: int, word: str, many: str | None = None) -> str:
    """ "1 item", "3 items"."""
    return "%d %s" % (count, word if count == 1 else (many or word + "s"))


def split_list(text: str) -> list[str]:
    """A comma-separated list from the command line or a config file, without blanks: "sku, name,,qty"."""
    return [part.strip() for part in text.split(",") if part.strip()]
