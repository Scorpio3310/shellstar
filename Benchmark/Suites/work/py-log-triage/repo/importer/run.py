"""Imports an export file and prints what it held: python3 -m importer.run FILE"""

import logging
import sys

from .parse import parse_record

log = logging.getLogger("importer.run")


def import_lines(lines):
    """The records of an export's lines, in their order. Blank lines and lines that start with # are skipped."""
    records = []
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        records.append(parse_record(line))
    return records


def summary(records):
    """The total amount of each kind of record, by kind, A to Z."""
    totals = {}
    for record in records:
        totals[record.kind] = totals.get(record.kind, 0) + record.amount
    return sorted(totals.items())


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    with open(argv[0], encoding="utf-8") as handle:
        records = import_lines(handle)
    log.info("imported %d records", len(records))
    for kind, total in summary(records):
        print("%s\t%d" % (kind, total))
    return 0


if __name__ == "__main__":
    sys.exit(main())
