"""Bin codes: where a bin is. `A-03-2` is aisle A, rack 3, level 2; `B-01` is rack 1 of aisle B, with no level;
a code of letters only, such as `TRANSIT`, is a bin with no place in the aisles.

A code is read leniently, as old databases and people write them (`a-03-2`, `A 03 2`, `A03/2`, `a3-2`), and kept
in one standard form: the aisle in capitals, the rack with at least two digits, then the level.
"""

from __future__ import annotations

import re
from typing import NamedTuple, Optional

from ..errors import ValidationError

_SEPARATOR = r"(?: *[-/] *| +)"
_PLACED = re.compile(r"^([A-Za-z]{1,2})%s?([0-9]{1,3})(?:%s([1-9]))?$" % (_SEPARATOR, _SEPARATOR))
_PLACELESS = re.compile(r"^[A-Za-z]+$")


class BinCode(NamedTuple):
    """A code in standard form, with the place it names (all None for a bin with no place)."""

    code: str
    aisle: Optional[str]
    rack: Optional[int]
    level: Optional[int]


def read(text: str) -> Optional[BinCode]:
    """The code in standard form, or None when it is not a bin code."""
    value = text.strip()
    if _PLACELESS.match(value):
        return BinCode(value.upper(), None, None, None)
    match = _PLACED.match(value)
    if not match:
        return None
    aisle, rack, level = match.group(1).upper(), int(match.group(2)), match.group(3)
    if rack < 1:
        return None
    code = "%s-%02d" % (aisle, rack) + ("" if level is None else "-%s" % level)
    return BinCode(code, aisle, rack, None if level is None else int(level))


def standard(text: str, field: str = "bin") -> BinCode:
    """The code in standard form, or a ValidationError for text that is not a bin code."""
    found = read(text)
    if found is None:
        raise ValidationError("not a bin code (AISLE-RACK or AISLE-RACK-LEVEL, or letters only): %r" % text, field)
    return found


def walking_key(aisle: Optional[str], rack: Optional[int], level: Optional[int], code: str) -> tuple:
    """The order a picker walks: aisle, rack and level (none before 1), and bins with no place last, by code."""
    if aisle is None:
        return (1, "", 0, 0, code)
    return (0, aisle, rack or 0, level or 0, code)
