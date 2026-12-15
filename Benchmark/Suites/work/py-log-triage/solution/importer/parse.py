"""Reads one line of the event export into a Record."""

import json
import re
from collections import namedtuple
from datetime import datetime, timedelta

Record = namedtuple("Record", "id source when kind amount")

# The keys of every line of the export.
FIELDS = ("id", "source", "ts", "kind", "amount")

# What a source may write after the time: Z for UTC, or its offset from UTC.
_ZONE = re.compile(r"(Z|[+-]\d{2}:\d{2})$")


def parse_timestamp(text):
    """A timestamp of the export as a naive datetime in UTC: the ledger keeps every time in UTC.

    Raises ValueError for a text that is not a timestamp.
    """
    offset = timedelta(0)
    zone = _ZONE.search(text)
    if zone:
        suffix = zone.group(1)
        text = text[:zone.start()]
        if suffix != "Z":
            hours, minutes = int(suffix[1:3]), int(suffix[4:6])
            if hours > 23 or minutes > 59:
                raise ValueError("not a UTC offset: %s" % suffix)
            offset = timedelta(hours=hours, minutes=minutes) * (1 if suffix[0] == "+" else -1)
    return datetime.strptime(text, "%Y-%m-%dT%H:%M:%S") - offset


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
