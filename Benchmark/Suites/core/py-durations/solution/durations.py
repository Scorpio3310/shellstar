"""Durations as people type them in the scheduler's settings: "90s", "1h30m", "2d 4h"."""

import re
from decimal import Decimal

# Seconds in each unit, largest first.
UNITS = (("d", 86400), ("h", 3600), ("m", 60), ("s", 1))

_PART = re.compile(r"(\d+(?:\.\d+)?)([dhmsDHMS])")


def parse_duration(text):
    """The number of whole seconds a duration stands for.

    The rules:

    - A duration is one or more parts. Each part is a number followed at once by its unit: "d" (days),
      "h" (hours), "m" (minutes) or "s" (seconds). No space between a number and its unit: "1 h" is wrong.
    - Units may be written in upper case too: "1H" is "1h".
    - Parts may stand together ("1h30m") or be separated by spaces ("1h 30m"). Spaces before the first
      part and after the last one are ignored.
    - Each unit may appear at most once, and the parts go from the largest unit to the smallest:
      "1h1h" and "30m1h" are wrong.
    - A number is digits, optionally with a decimal part: "1.5h" is 5400. It has no sign: "-5m" is wrong.
    - The total is rounded down to whole seconds: "0.5s" is 0 and "1.25m" is 75.
    - "0s" is 0.
    - An empty text, spaces alone, a number without a unit ("90") and anything not described here
      raise ValueError.
    """
    if not isinstance(text, str):
        raise ValueError("a duration is a text")
    rest = text.strip()
    if not rest:
        raise ValueError("an empty duration")
    order = [unit for unit, _ in UNITS]
    sizes = dict(UNITS)
    total = Decimal(0)
    last = -1
    while rest:
        match = _PART.match(rest)
        if not match:
            raise ValueError("cannot read %r" % text)
        number, unit = match.group(1), match.group(2).lower()
        place = order.index(unit)
        if place <= last:
            raise ValueError("units must go from the largest to the smallest, once each: %r" % text)
        last = place
        total += Decimal(number) * sizes[unit]
        rest = rest[match.end():]
        stripped = rest.lstrip(" ")
        rest = stripped
    return int(total)


def format_duration(seconds):
    """A whole number of seconds as the shortest duration text that parse_duration reads back.

    The parts go from the largest unit to the smallest and stand together without spaces; a unit whose
    part would be 0 is left out: 5400 is "1h30m", 86400 is "1d" and 90061 is "1d1h1m1s". 0 is "0s".
    A negative number of seconds raises ValueError.
    """
    if isinstance(seconds, bool) or not isinstance(seconds, int):
        raise ValueError("seconds must be a whole number")
    if seconds < 0:
        raise ValueError("seconds cannot be negative")
    if seconds == 0:
        return "0s"
    parts = []
    for unit, size in UNITS:
        count, seconds = divmod(seconds, size)
        if count:
            parts.append("%d%s" % (count, unit))
    return "".join(parts)
