"""The grouped stock report, `stock report --group-by FIELD`: one row per value of a text field, with the sums
of the rows' quantities and values."""

from __future__ import annotations

from decimal import Decimal
from itertools import groupby
from typing import Optional, Sequence

from ..errors import UsageError
from .fields import FIELDS, Field, field


def grouping_field(name: str) -> Field:
    """The field to group by: a text field of the stock report."""
    found = field(name)
    if found.numeric:
        raise UsageError("cannot group by %s" % found.name)
    return found


def columns(by: Field) -> tuple:
    return (by, FIELDS["qty"], FIELDS["value"])


def _key(by: Field):
    def key(row: dict) -> str:
        value = row.get(by.name)
        return "" if value is None else str(value)
    return key


def summarise(rows: Sequence[dict], by: Field) -> list:
    """The groups, A to Z. A group's value is the sum of its rows' values, which are already in cents."""
    key = _key(by)
    found = []
    for name, members in groupby(sorted(rows, key=key), key=key):
        members = list(members)
        found.append({
            by.name: name,
            "qty": sum(member["qty"] for member in members),
            "value": sum((member["value"] for member in members), Decimal("0.00")),
        })
    return found


def order(groups: list, by: Field, sort: Optional[str], desc: bool, limit: int) -> list:
    """Groups sorted by their name (the default), qty or value, then cut to ``limit`` (0 keeps all). Groups with
    the same qty or value stay A to Z, also when ``desc`` puts the largest first."""
    name = by.name if sort is None else sort
    field(name)
    if name not in (by.name, "qty", "value"):
        raise UsageError("cannot sort groups by %s" % name)
    if name == by.name:
        ordered = sorted(groups, key=lambda group: group[by.name], reverse=desc)
    else:
        sign = -1 if desc else 1
        ordered = sorted(groups, key=lambda group: (sign * group[name], group[by.name]))
    return ordered[:limit] if limit else ordered
