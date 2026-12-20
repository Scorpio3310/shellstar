"""The errors stockroom raises on purpose. The command prints their message after `stock: ` and exits with
their exit code; anything else is a bug and shows a traceback."""

from __future__ import annotations


class StockError(Exception):
    """An error the user can act on. Exit status 2 unless a subclass says otherwise."""

    exit_code = 2

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message

    def __str__(self) -> str:
        return self.message


class UsageError(StockError):
    """Options that do not go together, or a value an option does not take."""


class ValidationError(StockError):
    """A value that breaks a rule of the data: a SKU in the wrong form, a negative quantity, an unknown unit."""

    def __init__(self, message: str, field: str | None = None):
        super().__init__(message if field is None else "%s: %s" % (field, message))
        self.field = field
        self.reason = message


class NotFound(StockError):
    """A SKU, warehouse, bin or supplier that does not exist."""

    def __init__(self, kind: str, key: str):
        super().__init__("no such %s: %s" % (kind, key))
        self.kind = kind
        self.key = key


class AlreadyExists(StockError):
    def __init__(self, kind: str, key: str):
        super().__init__("%s already exists: %s" % (kind, key))
        self.kind = kind
        self.key = key


class InsufficientStock(StockError):
    """Taking more out of a bin than it holds."""

    def __init__(self, sku: str, location: str, on_hand: int, requested: int):
        super().__init__("not enough %s in %s: %d on hand, %d requested" % (sku, location, on_hand, requested))
        self.sku = sku
        self.location = location
        self.on_hand = on_hand
        self.requested = requested


class ConfigError(StockError):
    """A configuration file that cannot be read, or a setting with a value its schema refuses."""


class DatabaseError(StockError):
    """A database that is missing, newer than this version, or not a stockroom database."""


class ImportFailed(StockError):
    """A CSV import with rows that do not validate. Carries every problem found, each with its line."""

    def __init__(self, source: str, problems: list[tuple[int, str]]):
        self.source = source
        self.problems = problems
        first = problems[0] if problems else (0, "no rows")
        more = "" if len(problems) <= 1 else " (and %d more)" % (len(problems) - 1)
        super().__init__("%s:%d: %s%s" % (source, first[0], first[1], more))

    def lines(self) -> list[str]:
        return ["%s:%d: %s" % (self.source, line, problem) for line, problem in self.problems]


class ScansFailed(ImportFailed):
    """An import of handheld scans with scans that cannot be booked. The scans come from several files, so each
    problem names its file as well as its line."""

    def __init__(self, problems: list[tuple[str, int, str]]):
        super().__init__(problems[0][0], [(line, problem) for _, line, problem in problems])
        self.located = problems
        if len(problems) > 1:
            self.message = "%s:%d: %s (and %d more)" % (problems[0] + (len(problems) - 1,))

    def lines(self) -> list[str]:
        return ["%s:%d: %s" % problem for problem in self.located]
