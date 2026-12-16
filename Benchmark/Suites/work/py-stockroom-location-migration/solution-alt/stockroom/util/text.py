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


class Place(tuple):
    """A bin code in standard form with the place it names: (code, aisle, rack, level); the last three are None
    for a bin with no place in the aisles, such as TRANSIT."""

    __slots__ = ()

    def __new__(cls, code: str, aisle, rack, level):
        return super().__new__(cls, (code, aisle, rack, level))

    @property
    def code(self) -> str:
        return self[0]

    @property
    def aisle(self):
        return self[1]

    @property
    def rack(self):
        return self[2]

    @property
    def level(self):
        return self[3]

    def walking_key(self) -> tuple:
        """Aisles A to Z, racks and levels by number (no level first), bins with no place last by code."""
        if self.aisle is None:
            return (1, "", 0, -1, self.code)
        return (0, self.aisle, self.rack, 0 if self.level is None else self.level, self.code)


def _separator(value: str, at: int):
    """Where a separator starting at ``at`` ends: spaces, or one - or / with spaces around it. None if there is
    none."""
    end = at
    while end < len(value) and value[end] == " ":
        end += 1
    if end < len(value) and value[end] in "-/":
        end += 1
        while end < len(value) and value[end] == " ":
            end += 1
        return end
    return end if end > at else None


def _ascii_letter(ch: str) -> bool:
    return ("A" <= ch <= "Z") or ("a" <= ch <= "z")


def _ascii_digit(ch: str) -> bool:
    return "0" <= ch <= "9"


def place(value: str):
    """The place a bin code names, or None when it is not a bin code: AISLE [sep] RACK [sep LEVEL], or letters
    only for a bin with no place."""
    value = value.strip()
    if value and all(_ascii_letter(ch) for ch in value):
        return Place(value.upper(), None, None, None)
    at = 0
    while at < len(value) and _ascii_letter(value[at]):
        at += 1
    if not 1 <= at <= 2:
        return None
    aisle = value[:at].upper()
    after = _separator(value, at)
    if after is not None:
        at = after
    start = at
    while at < len(value) and _ascii_digit(value[at]):
        at += 1
    if not 1 <= at - start <= 3 or int(value[start:at]) == 0:
        return None
    rack = int(value[start:at])
    level = None
    if at < len(value):
        after = _separator(value, at)
        if after is None or after != len(value) - 1 or value[after] not in "123456789":
            return None
        level = int(value[after])
    code = "%s-%02d%s" % (aisle, rack, "" if level is None else "-%d" % level)
    return Place(code, aisle, rack, level)


def bin_code(value: str) -> "Place":
    """A bin code read by the rules above, or a ValidationError."""
    found = place(value)
    if found is None:
        raise ValidationError("not a bin code: %r (an aisle, a rack and maybe a level, such as A-03-2)" % value,
                              "bin")
    return found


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
