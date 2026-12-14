"""python3 -m report FILE [--columns A,B] [--sort COLUMN] [--desc] [--limit N]"""

import argparse
import sys

from .load import COLUMNS, ReportError, check_column, load_rows, sort_rows
from .render import render_table


def parse_arguments(argv):
    parser = argparse.ArgumentParser(prog="report", description="Prints a sales CSV file as a table.")
    parser.add_argument("file", help="the CSV file, with the columns " + ", ".join(COLUMNS))
    parser.add_argument("--columns", help="the columns to show, separated by commas (default: all)")
    parser.add_argument("--sort", metavar="COLUMN", help="sort the rows by this column")
    parser.add_argument("--desc", action="store_true", help="sort from the largest to the smallest")
    parser.add_argument("--limit", type=int, metavar="N", help="show only the first N rows")
    return parser.parse_args(argv)


def main(argv=None):
    arguments = parse_arguments(sys.argv[1:] if argv is None else argv)
    try:
        columns = COLUMNS
        if arguments.columns:
            columns = tuple(check_column(name.strip()) for name in arguments.columns.split(","))
        rows = load_rows(arguments.file)
        if arguments.sort:
            rows = sort_rows(rows, check_column(arguments.sort), arguments.desc)
        if arguments.limit is not None:
            if arguments.limit < 0:
                raise ReportError("--limit cannot be negative")
            rows = rows[:arguments.limit]
    except ReportError as error:
        print("report: %s" % error, file=sys.stderr)
        return 2
    sys.stdout.write(render_table(rows, columns))
    return 0
