"""Every setting stockroom reads, with its type, its default and the values it takes.

A setting is named ``section.key`` after the INI section it lives in. Values arrive as text (from a file or the
command line) and are parsed here; a value a setting does not take raises ValueError with a message for people.
"""

from __future__ import annotations

import re
from decimal import Decimal, InvalidOperation
from typing import Any, Callable, Optional, Sequence

TRUE = ("1", "true", "yes", "on")
FALSE = ("0", "false", "no", "off")


class Option:
    """One setting."""

    kind = "str"

    def __init__(self, section: str, key: str, default: Any, help: str = ""):
        self.section = section
        self.key = key
        self.default = default
        self.help = help

    @property
    def name(self) -> str:
        return "%s.%s" % (self.section, self.key)

    @property
    def variable(self) -> str:
        """The environment variable that sets it: STOCK_REPORT_LIMIT for report.limit."""
        return "STOCK_%s_%s" % (self.section.upper(), self.key.upper())

    def parse(self, text: str) -> Any:
        """The value of a setting given as text. Raises ValueError."""
        return text.strip()

    def show(self, value: Any) -> str:
        """A value as text, as a config file would hold it."""
        return str(value)

    def describe(self) -> str:
        return self.kind


class Text(Option):
    kind = "str"

    def __init__(self, section: str, key: str, default: str, help: str = "", pattern: Optional[str] = None,
                 rule: str = ""):
        super().__init__(section, key, default, help)
        self.pattern = re.compile(pattern) if pattern else None
        self.rule = rule

    def parse(self, text: str) -> str:
        value = text.strip()
        if self.pattern is not None and not self.pattern.match(value):
            raise ValueError("%s: %r" % (self.rule or "not a valid value", text))
        return value


class Integer(Option):
    kind = "int"

    def __init__(self, section: str, key: str, default: int, help: str = "", minimum: Optional[int] = None,
                 maximum: Optional[int] = None):
        super().__init__(section, key, default, help)
        self.minimum = minimum
        self.maximum = maximum

    def parse(self, text: str) -> int:
        cleaned = text.strip()
        if not re.match(r"^[+-]?\d+$", cleaned):
            raise ValueError("not a whole number: %r" % text)
        value = int(cleaned)
        if self.minimum is not None and value < self.minimum:
            raise ValueError("must be at least %d, not %d" % (self.minimum, value))
        if self.maximum is not None and value > self.maximum:
            raise ValueError("must be at most %d, not %d" % (self.maximum, value))
        return value

    def describe(self) -> str:
        if self.minimum is not None and self.maximum is not None:
            return "int %d-%d" % (self.minimum, self.maximum)
        if self.minimum is not None:
            return "int >= %d" % self.minimum
        return "int"


class Boolean(Option):
    kind = "bool"

    def parse(self, text: str) -> bool:
        cleaned = text.strip().lower()
        if cleaned in TRUE:
            return True
        if cleaned in FALSE:
            return False
        raise ValueError("not true or false: %r" % text)

    def show(self, value: Any) -> str:
        return "true" if value else "false"


class Choice(Option):
    kind = "choice"

    def __init__(self, section: str, key: str, default: str, choices: Sequence[str], help: str = ""):
        super().__init__(section, key, default, help)
        self.choices = tuple(choices)

    def parse(self, text: str) -> str:
        cleaned = text.strip().lower()
        if cleaned not in self.choices:
            raise ValueError("must be one of %s, not %r" % (", ".join(self.choices), text))
        return cleaned

    def describe(self) -> str:
        return "one of " + ", ".join(self.choices)


class DecimalOption(Option):
    kind = "decimal"

    def __init__(self, section: str, key: str, default: Decimal, help: str = "",
                 minimum: Optional[Decimal] = None):
        super().__init__(section, key, default, help)
        self.minimum = minimum

    def parse(self, text: str) -> Decimal:
        try:
            value = Decimal(text.strip())
        except InvalidOperation:
            raise ValueError("not a number: %r" % text)
        if not value.is_finite():
            raise ValueError("not a number: %r" % text)
        if self.minimum is not None and value < self.minimum:
            raise ValueError("must be at least %s, not %s" % (self.minimum, value))
        return value


class Path(Option):
    """A file path. A relative path in a config file is relative to that file's folder (the loader resolves it);
    one on the command line is relative to the current folder."""

    kind = "path"

    def parse(self, text: str) -> str:
        value = text.strip()
        if not value:
            raise ValueError("a path is required")
        return value


class List(Option):
    """A comma-separated list of names. ``allowed``, when given, says which names it may hold."""

    kind = "list"

    def __init__(self, section: str, key: str, default: Sequence[str], help: str = "",
                 allowed: Optional[Callable[[], Sequence[str]]] = None):
        super().__init__(section, key, tuple(default), help)
        self.allowed = allowed

    def parse(self, text: str) -> tuple:
        values = tuple(part.strip() for part in text.split(",") if part.strip())
        if not values:
            raise ValueError("must name at least one value")
        if self.allowed is not None:
            known = self.allowed()
            unknown = [value for value in values if value not in known]
            if unknown:
                raise ValueError("unknown %s: %s" % ("value" if len(unknown) == 1 else "values", ", ".join(unknown)))
        return values

    def show(self, value: Any) -> str:
        return ",".join(value)


def _report_fields() -> Sequence[str]:
    from ..reports.fields import FIELDS

    return tuple(FIELDS)


SCHEMA: tuple = (
    Path("store", "path", "stockroom.db", "the SQLite database"),
    Integer("store", "timeout", 5, "seconds to wait for a locked database", minimum=1, maximum=60),
    Integer("display", "decimals", 2, "decimals shown for costs and values", minimum=0, maximum=4),
    Text("display", "currency", "EUR", "the currency values are in", pattern=r"^[A-Z]{3}$",
         rule="not a three-letter currency code"),
    Text("display", "date_format", "%Y-%m-%d", "how dates are shown (strftime)"),
    List("report", "columns", ("sku", "name", "warehouse", "bin", "qty", "unit", "value"),
         "the stock report's columns", allowed=_report_fields),
    Text("report", "sort", "sku", "the field the stock report is sorted by"),
    Integer("report", "limit", 0, "the most rows the stock report shows; 0 for all", minimum=0),
    Text("import", "delimiter", ",", "the CSV delimiter", pattern=r"^.$", rule="must be one character"),
    Text("import", "encoding", "utf-8", "the encoding of CSV files"),
    Integer("import", "max_errors", 20, "problems an import lists before it gives up", minimum=1, maximum=1000),
    Boolean("stock", "allow_negative", False, "let shipping take a bin below zero"),
    Choice("stock", "costing", "average", ("average", "last"),
           "how a receipt's price sets the unit cost: the weighted average, or the last price paid"),
    Integer("reorder", "default_lead_days", 7, "lead time for suppliers that do not state one", minimum=0,
            maximum=365),
    Integer("reorder", "safety_days", 2, "days of stock kept beyond the lead time", minimum=0, maximum=365),
    Integer("reorder", "pack_size", 1, "suggested quantities are rounded up to a multiple of this", minimum=1),
    DecimalOption("reorder", "min_order_value", Decimal("0"),
                  "`po suggest` makes no draft worth less than this; 0 for no minimum", minimum=Decimal("0")),
)

OPTIONS = {option.name: option for option in SCHEMA}
BY_VARIABLE = {option.variable: option for option in SCHEMA}
SECTIONS = tuple(dict.fromkeys(option.section for option in SCHEMA))


def option(name: str) -> Option:
    """The setting called ``section.key``. Raises KeyError for one that does not exist."""
    return OPTIONS[name]


def defaults() -> dict:
    return {option.name: option.default for option in SCHEMA}
