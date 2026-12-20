"""Importing the handhelds' scans: the JSON Lines files the scanners write at the end of a shift, one scan a line.
Each scan is booked as `stock receive`, `ship`, `move` or `count` would book it, stamped with the scan's time in
UTC and with the handheld and the scan's number as its reference (``SCAN H2#57``). All or nothing, like the CSV
imports.

A scan::

    {"device": "H2", "seq": 57, "at": "2026-03-13T09:40:12+01:00", "op": "move", "sku": "BOLT-M8", "qty": 200,
     "from": "MAIN/A-01", "to": "MAIN/B-01"}

``device`` is the handheld's code and ``seq`` the number it gave the scan (each handheld counts its own scans
up), ``at`` the handheld's clock with its UTC offset (or Z). ``op`` is ``receive`` (into ``to``), ``ship`` (out
of ``from``), ``move`` (``from`` and ``to``) or ``count`` (``bin``; ``qty`` is what was counted). ``lot`` is
optional, for items that track lots. Blank lines are skipped.
"""

from __future__ import annotations

import heapq
import json
import os
import sqlite3
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Iterator, Optional, Sequence

from ..config import Config
from ..errors import ScansFailed, StockError, ValidationError
from ..services import inventory, lots
from ..util import dates

PLACES = {"receive": ("to",), "ship": ("from",), "move": ("from", "to"), "count": ("bin",)}


@dataclass
class Scan:
    source: str
    line: int
    device: str
    seq: int
    at: datetime
    op: str
    sku: str
    qty: Any
    places: dict
    lot: Optional[str] = None

    @property
    def name(self) -> str:
        """The scan as people name it: the handheld and its number, "H2#57"."""
        return "%s#%d" % (self.device, self.seq)

    @property
    def where(self) -> str:
        return "%s:%d" % (self.source, self.line)


def parse_time(value: Any) -> datetime:
    """A scan's time: ISO 8601 with a UTC offset or Z, to the second."""
    if not isinstance(value, str) or not value.strip():
        raise ValidationError("missing", "at")
    cleaned = value.strip()
    if cleaned[-1:] in ("Z", "z"):
        cleaned = cleaned[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(cleaned)
    except ValueError:
        parsed = None
    if parsed is None or parsed.tzinfo is None:
        raise ValidationError("not a time with a UTC offset: %r" % value, "at")
    return parsed.replace(microsecond=0)


def _text(record: dict, field: str) -> str:
    value = record.get(field)
    if not isinstance(value, str) or not value.strip():
        raise ValidationError("missing", field)
    return value.strip()


def parse(source: str, line: int, text: str) -> Scan:
    """One line of a scanner's file."""
    try:
        record = json.loads(text)
    except ValueError:
        record = None
    if not isinstance(record, dict):
        raise ValidationError("not a JSON object")
    device = _text(record, "device").upper()
    seq = record.get("seq")
    if isinstance(seq, bool) or not isinstance(seq, int) or seq < 1:
        raise ValidationError("not a whole number above zero: %r" % (seq,), "seq")
    at = parse_time(record.get("at"))
    op = record.get("op")
    if op not in PLACES:
        raise ValidationError("must be receive, ship, move or count: %r" % (op,), "op")
    places = {field: _text(record, field) for field in PLACES[op]}
    lot = record.get("lot")
    if lot is not None and not isinstance(lot, str):
        raise ValidationError("not a lot: %r" % (lot,), "lot")
    return Scan(source, line, device, seq, at, op, _text(record, "sku"), record.get("qty"), places, lot or None)


def read(path: str) -> Iterator[tuple[int, str]]:
    """The lines of a file that are not blank, with their numbers."""
    try:
        handle = open(path, encoding="utf-8")
    except OSError as error:
        raise StockError("cannot read %s: %s" % (path, error.strerror or error))
    with handle:
        try:
            for number, text in enumerate(handle, start=1):
                if text.strip():
                    yield number, text
        except UnicodeDecodeError as error:
            raise StockError("cannot read %s: %s" % (path, error))


def merged(scans: Sequence[Scan]) -> list[tuple[datetime, Scan]]:
    """The scans as they happened, each with the time to stamp it with.

    Every handheld is a stream of its scans in the order of their numbers. The streams are merged as they
    stand: the next scan is the earliest of the streams' next scans (an instant, whatever the UTC offset), the
    handheld whose code sorts first when two are the same. A handheld whose clock went back keeps the time it
    had reached: its scan is stamped with the latest time that handheld showed before it."""
    streams: dict[str, list[Scan]] = {}
    for scan in scans:
        streams.setdefault(scan.device, []).append(scan)
    heads = []
    for device, stream in streams.items():
        stream.sort(key=lambda scan: scan.seq)
        heads.append((stream[0].at, device, 0))
    heapq.heapify(heads)
    reached: dict[str, datetime] = {}
    order: list[tuple[datetime, Scan]] = []
    while heads:
        _, device, index = heapq.heappop(heads)
        scan = streams[device][index]
        when = max(reached.get(device, scan.at), scan.at)
        reached[device] = when
        order.append((when, scan))
        if index + 1 < len(streams[device]):
            heapq.heappush(heads, (streams[device][index + 1].at, device, index + 1))
    return order


def book(conn: sqlite3.Connection, scan: Scan, config: Config, when: Optional[datetime] = None) -> None:
    """Books one scan, stamped with ``when`` (its own time unless said)."""
    at = dates.stamp(when or scan.at)
    reference = "SCAN " + scan.name
    if scan.op == "receive":
        inventory.receive(conn, scan.sku, scan.qty, scan.places["to"], reference=reference,
                          costing_method=config["stock.costing"], lot=scan.lot, at=at)
    elif scan.op == "ship":
        lots.ship(conn, scan.sku, scan.qty, scan.places["from"], lot=scan.lot, reference=reference,
                  allow_negative=config["stock.allow_negative"], at=at)
    elif scan.op == "move":
        lots.move(conn, scan.sku, scan.qty, scan.places["from"], scan.places["to"], lot=scan.lot,
                  reference=reference, at=at)
    else:
        inventory.count(conn, scan.sku, scan.places["bin"], scan.qty, lot=scan.lot, reference=reference, at=at)


def import_scans(conn: sqlite3.Connection, paths: Sequence[str], config: Config, *, dry_run: bool = False) -> int:
    """Books every scan of the files as they happened (``merged``), not file by file; returns how many were
    booked. Problems are listed by file, in the order the files were given, then by line."""
    limit = config["import.max_errors"]
    rank = {}
    problems: dict[tuple[int, int], str] = {}
    first: dict[tuple[str, int], str] = {}
    found: list[Scan] = []
    names: dict[int, str] = {}
    for index, path in enumerate(paths):
        source = os.path.basename(path)
        names[index] = source
        for line, text in read(path):
            try:
                scan = parse(source, line, text)
                seen = first.setdefault((scan.device, scan.seq), scan.where)
                if seen != scan.where:
                    raise ValidationError("%s appears again (first at %s)" % (scan.name, seen), "seq")
            except StockError as error:
                problems[(index, line)] = str(error)
            else:
                rank[id(scan)] = index
                found.append(scan)
    if not found and not problems:
        problems[(0, 1)] = "no scans to import"
    conn.execute("BEGIN IMMEDIATE")
    try:
        for when, scan in merged(found):
            if len(problems) >= limit:
                break
            try:
                book(conn, scan, config, when)
            except StockError as error:
                problems[(rank[id(scan)], scan.line)] = str(error)
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("ROLLBACK" if problems or dry_run else "COMMIT")
    if problems:
        listed = sorted(problems.items())[:limit]
        raise ScansFailed([(names[index], line, message) for (index, line), message in listed])
    return len(found)
