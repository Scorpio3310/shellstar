"""Reads one line of the event export into a Record."""

import json
import re
from collections import namedtuple
from datetime import datetime, timezone

# The export's times: seconds always, then Z or an offset from UTC when the source wrote one.
_STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})?")

Record = namedtuple("Record", "id source when kind amount")

# The keys of every line of the export.
FIELDS = ("id", "source", "ts", "kind", "amount")


def parse_timestamp(text):
    """A timestamp of the export as a naive datetime in UTC: the ledger keeps every time in UTC.

    Raises ValueError for a text that is not a timestamp.
    """
    if not _STAMP.fullmatch(text):
        raise ValueError("not a timestamp: %r" % text)
    if len(text) == 19:
        return datetime.strptime(text, "%Y-%m-%dT%H:%M:%S")
    aware = datetime.strptime(text, "%Y-%m-%dT%H:%M:%S%z")
    return aware.astimezone(timezone.utc).replace(tzinfo=None)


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
