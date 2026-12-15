"""The exceptions tabletext raises. All of them are ValueErrors, so callers that only care about bad input can
catch that."""

from __future__ import annotations


class TableError(ValueError):
    """A table that cannot be built or rendered as asked."""


class ColumnError(TableError):
    """A column that is not valid: no name, a name used twice, an unknown alignment, a width too small."""


class StyleError(TableError):
    """A style name that tabletext does not know."""

    def __init__(self, name, known):
        self.name = name
        self.known = tuple(known)
        super().__init__("unknown style %r (known: %s)" % (name, ", ".join(self.known)))
