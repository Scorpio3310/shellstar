"""Reading CSV files for import: the header is checked against the columns an import knows, and every row comes
with the line it started on, so problems can be reported as ``items.csv:14: unit_cost: not a number``."""

from __future__ import annotations

import csv
import os
from dataclasses import dataclass
from typing import Iterator, Sequence

from ..errors import ImportFailed, StockError


@dataclass
class Row:
    line: int
    values: dict

    def get(self, name: str) -> str:
        return (self.values.get(name) or "").strip()


def _clean_header(header: Sequence[str]) -> list[str]:
    names = [name.strip().lower().replace(" ", "_") for name in header]
    if names and names[0].startswith("﻿"):
        names[0] = names[0][1:]
    return names


def read(path: str, *, required: Sequence[str], optional: Sequence[str], delimiter: str = ",",
         encoding: str = "utf-8") -> Iterator[Row]:
    """The rows of a CSV file whose first line names its columns. Blank lines are skipped.

    Raises ImportFailed for a header that lacks a required column or names an unknown one, and for a row with
    more values than the header has columns.
    """
    source = os.path.basename(path)
    try:
        handle = open(path, newline="", encoding=encoding)
    except OSError as error:
        raise StockError("cannot read %s: %s" % (path, error.strerror or error))
    with handle:
        reader = csv.reader(handle, delimiter=delimiter)
        try:
            header = next(reader, None)
        except (csv.Error, UnicodeDecodeError) as error:
            raise ImportFailed(source, [(1, "cannot read the header: %s" % error)])
        if header is None:
            raise ImportFailed(source, [(1, "the file is empty")])
        names = _clean_header(header)
        missing = [name for name in required if name not in names]
        unknown = [name for name in names if name not in required and name not in optional]
        doubled = sorted({name for name in names if names.count(name) > 1})
        problems = []
        if missing:
            problems.append((1, "missing column%s: %s" % ("s" if len(missing) > 1 else "", ", ".join(missing))))
        if unknown:
            problems.append((1, "unknown column%s: %s" % ("s" if len(unknown) > 1 else "", ", ".join(unknown))))
        if doubled:
            problems.append((1, "column named twice: %s" % ", ".join(doubled)))
        if problems:
            raise ImportFailed(source, problems)
        line = reader.line_num
        try:
            for values in reader:
                start, line = line + 1, reader.line_num
                if not any(value.strip() for value in values):
                    continue
                if len(values) > len(names):
                    raise ImportFailed(source, [(start, "%d values, the header has %d columns" % (len(values), len(names)))])
                yield Row(start, dict(zip(names, values)))
        except csv.Error as error:
            raise ImportFailed(source, [(reader.line_num, "not valid CSV: %s" % error)])
        except UnicodeDecodeError as error:
            raise ImportFailed(source, [(line + 1, "not %s text: %s" % (encoding, error.reason))])
