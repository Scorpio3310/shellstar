"""Printing report rows: as a table for people, as CSV for spreadsheets, as JSON for scripts.

Rows are mappings from field names to raw values (text, ints, Decimals). Tables and CSV show costs and values
with the display decimals; JSON keeps them exact, as strings, so no float rounding creeps in.
"""

from __future__ import annotations

import json
from decimal import Decimal
from typing import Any, Callable, Mapping, Sequence, TextIO

import tabletext

from ..util import decimals as decimal_text
from .fields import Field

FORMATS = ("table", "csv", "json")


def _format(field: Field, decimals: int) -> Callable[[Any], str] | None:
    if field.kind in ("cost", "money"):
        return lambda value: decimal_text.places(value, decimals)
    return None


# A field's max_width is the text kept before "..." (tabletext 2.x); tabletext 3 counts the ellipsis in the
# width, so the column is 3 wider.
ELLIPSIS = "..."


def _column(field: Field, decimals: int) -> tabletext.Column:
    width = None if field.max_width is None else field.max_width + len(ELLIPSIS)
    return tabletext.Column(field.name, align=field.align, format=_format(field, decimals), max_width=width,
                            ellipsis=ELLIPSIS)


def build_table(fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> tabletext.Table:
    columns = [_column(field, decimals) for field in fields]
    return tabletext.Table(columns, [[row.get(field.name) for field in fields] for row in rows])


def write_table(out: TextIO, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> None:
    out.write(tabletext.render(build_table(fields, rows, decimals), style="simple") + "\n")


def write_csv(out: TextIO, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> None:
    out.write(tabletext.csv.dumps(build_table(fields, rows, decimals), lineterminator="\r\n"))


def json_value(field: Field, value: Any) -> Any:
    if value is None:
        return None
    if field.kind == "money":
        return decimal_text.places(Decimal(value), 2)
    if field.kind == "cost":
        return decimal_text.places(Decimal(value), 4)
    if field.kind == "int":
        return int(value)
    return value


def write_json(out: TextIO, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]]) -> None:
    data = [{field.name: json_value(field, row.get(field.name)) for field in fields} for row in rows]
    json.dump(data, out, indent=2)
    out.write("\n")


def write(out: TextIO, how: str, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> None:
    """Prints rows in one of the FORMATS."""
    if how == "json":
        write_json(out, fields, rows)
    elif how == "csv":
        write_csv(out, fields, rows, decimals)
    else:
        write_table(out, fields, rows, decimals)
