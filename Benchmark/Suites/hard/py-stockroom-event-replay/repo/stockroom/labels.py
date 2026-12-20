"""Labels for shelves, bins and boxes: `stock label`.

A label is a title (the SKU or the location, large), a few lines of text and a barcode of the title. It prints as
plain text, for a sheet printer and a Code 39 barcode font (the barcode line is the code between asterisks), or
as ZPL for the Zebra label printer at the packing bench: 50 mm wide at 8 dots per millimetre, Code 128.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass, field
from typing import Sequence

from .errors import ValidationError
from .model import Location
from .repo import items as item_repo
from .repo import locations as location_repo
from .repo import lots as lot_repo
from .util import text

FORMATS = ("text", "zpl")
TEXT_WIDTH = 32          # characters inside the frame of a text label
ZPL_WIDTH = 400          # dots: 50 mm at 8 dots/mm
ZPL_TITLE_CHARS = 15     # characters of 48-dot text that fit across it
ZPL_LINE_CHARS = 26      # characters of 28-dot text
MAX_COPIES = 500


@dataclass
class Label:
    title: str
    lines: list = field(default_factory=list)
    barcode: str = ""


def item_label(conn: sqlite3.Connection, sku: str) -> Label:
    item = item_repo.get(conn, text.sku(sku))
    lines = [item.name, "%s, per %s" % (item.category, item.unit)]
    if item.supplier:
        lines.append("supplier %s" % item.supplier)
    return Label(item.sku, lines, item.sku)


def bin_labels(conn: sqlite3.Connection, where: str) -> list[Label]:
    """A label for one bin (WAREHOUSE/BIN), or for every bin of a warehouse (WAREHOUSE)."""
    if "/" in where:
        found = [location_repo.get_bin(conn, Location.parse(where))]
    else:
        code = location_repo.get_warehouse(conn, text.code(where, "warehouse")).code
        found = location_repo.bins(conn, code)
        if not found:
            raise ValidationError("%s has no bins" % code, "warehouse")
    names = {warehouse.code: warehouse.name for warehouse in location_repo.warehouses(conn)}
    return [Label(str(place.location), [names[place.warehouse]] + ([place.note] if place.note else []),
                  str(place.location)) for place in found]


def lot_label(conn: sqlite3.Connection, sku: str, lot: str) -> Label:
    item = item_repo.get(conn, text.sku(sku))
    found = lot_repo.get(conn, item.sku, text.lot(lot))
    lines = [item.name, "lot %s" % found.code, "expires %s" % (found.expires_on or "never")]
    return Label(item.sku, lines, "%s:%s" % (item.sku, found.code))


def _clip(line: str, width: int) -> str:
    return line if len(line) <= width else line[:width - 3] + "..."


def render_text(labels: Sequence[Label], copies: int = 1) -> str:
    """Framed labels, one after another with a blank line between them."""
    rule = "+" + "-" * (TEXT_WIDTH + 2) + "+"
    printed = []
    for label in labels:
        body = [label.title] + list(label.lines) + ["", "*%s*" % label.barcode]
        framed = [rule] + ["| %s |" % _clip(line, TEXT_WIDTH).ljust(TEXT_WIDTH) for line in body] + [rule]
        printed.extend(["\n".join(framed)] * copies)
    return "\n\n".join(printed) + "\n"


def zpl_field(value: str) -> str:
    """Text for a ZPL field: ``^FH`` makes ``_`` start a hex escape, so the characters ZPL gives a meaning to are
    written as escapes."""
    return value.replace("_", "_5F").replace("^", "_5E").replace("~", "_7E")


def render_zpl(labels: Sequence[Label], copies: int = 1) -> str:
    """One ZPL format per label, UTF-8 (``^CI28``), printed ``copies`` times (``^PQ``)."""
    formats = []
    for label in labels:
        commands = ["^XA", "^CI28", "^PW%d" % ZPL_WIDTH,
                    "^FO24,24^A0N,48,48^FH^FD%s^FS" % zpl_field(_clip(label.title, ZPL_TITLE_CHARS))]
        y = 84
        for line in label.lines:
            commands.append("^FO24,%d^A0N,28,28^FH^FD%s^FS" % (y, zpl_field(_clip(line, ZPL_LINE_CHARS))))
            y += 34
        commands.append("^FO24,%d^BY2^BCN,80,Y,N,N^FH^FD%s^FS" % (y + 10, zpl_field(label.barcode)))
        commands.extend(["^PQ%d" % copies, "^XZ"])
        formats.append("\n".join(commands))
    return "\n".join(formats) + "\n"


def render(labels: Sequence[Label], how: str, copies: int = 1) -> str:
    if copies < 1 or copies > MAX_COPIES:
        raise ValidationError("must be 1 to %d, not %d" % (MAX_COPIES, copies), "copies")
    if how == "zpl":
        return render_zpl(labels, copies)
    return render_text(labels, copies)

