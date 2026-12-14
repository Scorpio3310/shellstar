"""Draws rows as a plain text table."""

from decimal import Decimal


def cell(column, value):
    """One value as it is shown: amounts with two decimals, everything else as it is."""
    if column == "amount":
        return str(Decimal(value).quantize(Decimal("0.01")))
    return str(value)


def render_table(rows, columns):
    """A table: a header line, a line of dashes and one line per row.

    Columns are as wide as their widest value or name and two spaces apart. Amounts are aligned to the
    right, everything else to the left. Lines have no spaces at their end.
    """
    cells = [[cell(column, row[column]) for column in columns] for row in rows]
    widths = [max([len(column)] + [len(line[index]) for line in cells]) for index, column in enumerate(columns)]

    def line(values):
        parts = []
        for index, value in enumerate(values):
            if columns[index] == "amount":
                parts.append(value.rjust(widths[index]))
            else:
                parts.append(value.ljust(widths[index]))
        return "  ".join(parts).rstrip()

    lines = [line(list(columns)), line(["-" * width for width in widths])]
    lines += [line(values) for values in cells]
    return "\n".join(lines) + "\n"
