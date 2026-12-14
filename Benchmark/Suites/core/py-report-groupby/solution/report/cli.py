"""python3 -m report FILE [--columns A,B] [--sort COLUMN] [--desc] [--limit N] [--group-by COLUMN]"""

import argparse
import sys

from .load import COLUMNS, ReportError, check_column, group_rows, load_rows, sort_rows
from .render import render_table


def parse_arguments(argv):
    parser = argparse.ArgumentParser(prog="report", description="Prints a sales CSV file as a table.")
    parser.add_argument("file", help="the CSV file, with the columns " + ", ".join(COLUMNS))
    parser.add_argument("--columns", help="the columns to show, separated by commas (default: all)")
    parser.add_argument("--sort", metavar="COLUMN", help="sort the rows by this column")
    parser.add_argument("--desc", action="store_true", help="sort from the largest to the smallest")
    parser.add_argument("--limit", type=int, metavar="N", help="show only the first N rows")
    parser.add_argument("--group-by", metavar="COLUMN", help="sum the amounts per value of this column")
    return parser.parse_args(argv)


def main(argv=None):
    arguments = parse_arguments(sys.argv[1:] if argv is None else argv)
    try:
        columns = COLUMNS
        if arguments.columns:
            columns = tuple(check_column(name.strip()) for name in arguments.columns.split(","))
        group = check_column(arguments.group_by) if arguments.group_by else None
        rows = load_rows(arguments.file)
        if group:
            rows = group_rows(rows, group)
            columns = (group, "amount")
        if arguments.sort:
            column = check_column(arguments.sort)
            if group and column not in columns:
                raise ReportError("groups can be sorted by %s or amount, not %s" % (group, column))
            rows = sort_rows(rows, column, arguments.desc)
        if arguments.limit is not None:
            if arguments.limit < 0:
                raise ReportError("--limit cannot be negative")
            rows = rows[:arguments.limit]
    except ReportError as error:
        print("report: %s" % error, file=sys.stderr)
        return 2
    sys.stdout.write(render_table(rows, columns))
    return 0
