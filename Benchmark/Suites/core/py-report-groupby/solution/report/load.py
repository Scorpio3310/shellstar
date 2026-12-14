"""Reads a report's CSV file into rows."""

import csv
from decimal import Decimal, InvalidOperation

# The columns every report file has, in order. "amount" is money, the rest is text.
COLUMNS = ("date", "region", "product", "amount")


class ReportError(Exception):
    """A problem with the file or the options, said in words for the person who ran the report."""


def load_rows(path):
    """The rows of a CSV file, as dicts with the COLUMNS as keys and the amount as a Decimal."""
    try:
        with open(path, newline="", encoding="utf-8") as handle:
            reader = csv.DictReader(handle)
            if tuple(reader.fieldnames or ()) != COLUMNS:
                raise ReportError("expected the columns %s" % ", ".join(COLUMNS))
            rows = []
            for number, row in enumerate(reader, start=2):
                try:
                    row["amount"] = Decimal(row["amount"])
                except InvalidOperation:
                    raise ReportError("line %d: %r is not an amount" % (number, row["amount"]))
                rows.append(row)
            return rows
    except OSError as error:
        raise ReportError("cannot read %s: %s" % (path, error.strerror))


def check_column(name):
    """The column's name, or ReportError when there is no such column."""
    if name not in COLUMNS:
        raise ReportError("unknown column: %s" % name)
    return name


def sort_rows(rows, column, descending=False):
    """The rows sorted by one column: amounts by value, the rest as text. Equal rows keep their order."""
    return sorted(rows, key=lambda row: row[column], reverse=descending)


def group_rows(rows, column):
    """One row per value of a column, A to Z, with the sum of its rows' amounts."""
    totals = {}
    for row in rows:
        totals[row[column]] = totals.get(row[column], Decimal(0)) + row["amount"]
    return [{column: name, "amount": totals[name]} for name in sorted(totals)]
