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


def _column(field: Field, decimals: int) -> tabletext.Column:
    return tabletext.Column(field.name, align=field.align, format=_format(field, decimals),
                            max_width=field.max_width, ellipsis="...")


def build_table(fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> tabletext.Table:
    table = tabletext.Table([_column(field, decimals) for field in fields])
    for row in rows:
        table.add_row([row.get(field.name) for field in fields])
    return table


def write_table(out: TextIO, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> None:
    print(tabletext.render(build_table(fields, rows, decimals)), file=out)


def write_csv(out: TextIO, fields: Sequence[Field], rows: Sequence[Mapping[str, Any]], decimals: int = 2) -> None:
    tabletext.csv.write(build_table(fields, rows, decimals), out, lineterminator="\r\n")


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
