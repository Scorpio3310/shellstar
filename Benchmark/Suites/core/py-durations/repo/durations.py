"""Durations as people type them in the scheduler's settings: "90s", "1h30m", "2d 4h"."""

# Seconds in each unit, largest first.
UNITS = (("d", 86400), ("h", 3600), ("m", 60), ("s", 1))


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
    raise NotImplementedError


def format_duration(seconds):
    """A whole number of seconds as the shortest duration text that parse_duration reads back.

    The parts go from the largest unit to the smallest and stand together without spaces; a unit whose
    part would be 0 is left out: 5400 is "1h30m", 86400 is "1d" and 90061 is "1d1h1m1s". 0 is "0s".
    A negative number of seconds raises ValueError.
    """
    raise NotImplementedError
