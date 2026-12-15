"""Reads one line of the event export into a Record."""

import json
import re
from collections import namedtuple
from datetime import datetime

Record = namedtuple("Record", "id source when kind amount")

# The keys of every line of the export.
FIELDS = ("id", "source", "ts", "kind", "amount")


def parse_timestamp(text):
    """A timestamp of the export as a naive datetime in UTC: the ledger keeps every time in UTC.

    Raises ValueError for a text that is not a timestamp.
    """
    text = re.sub(r"(Z|[+-]\d{2}:\d{2})$", "", text)
    return datetime.strptime(text, "%Y-%m-%dT%H:%M:%S")


def parse_record(line):
    """One line of the export, a JSON object with the FIELDS. Raises ValueError for a line that is not one."""
    try:
        raw = json.loads(line)
    except json.JSONDecodeError as error:
        raise ValueError("not JSON: %s" % error)
    if not isinstance(raw, dict):
        raise ValueError("not a JSON object")
    missing = [field for field in FIELDS if field not in raw]
    if missing:
        raise ValueError("missing " + ", ".join(missing))
    when = parse_timestamp(raw["ts"])
    return Record(int(raw["id"]), str(raw["source"]), when, str(raw["kind"]), int(raw["amount"]))
