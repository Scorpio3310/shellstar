"""`stock label ...`: labels for items, bins and lots, as text or ZPL."""

from __future__ import annotations

import argparse

from .. import labels
from ..errors import StockError
from ..util import text
from .context import Context


def _copies(value: str) -> int:
    try:
        return int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("not a whole number: %r" % value)


def _options(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--copies", type=_copies, default=1, metavar="N", help="print each label N times")
    parser.add_argument("--format", choices=labels.FORMATS, default="text",
                        help="text for a sheet printer (default), zpl for a Zebra label printer")
    parser.add_argument("--out", metavar="FILE", help="write to FILE instead of standard output")


def register(commands: argparse._SubParsersAction) -> None:
    label = commands.add_parser("label", help="print labels for items, bins or lots")
    kinds = label.add_subparsers(dest="kind", metavar="KIND", parser_class=type(label))
    kinds.required = True

    item = kinds.add_parser("item", help="shelf labels for items")
    item.add_argument("skus", nargs="+", metavar="SKU")
    _options(item)
    item.set_defaults(run=run_label)

    place = kinds.add_parser("bin", help="labels for bins: WAREHOUSE/BIN, or WAREHOUSE for all its bins")
    place.add_argument("places", nargs="+", metavar="WHERE")
    _options(place)
    place.set_defaults(run=run_label)

    lot = kinds.add_parser("lot", help="a box label for one lot of an item")
    lot.add_argument("sku")
    lot.add_argument("lot")
    _options(lot)
    lot.set_defaults(run=run_label)


def _labels(ctx: Context, args: argparse.Namespace) -> list:
    conn = ctx.db()
    if args.kind == "item":
        return [labels.item_label(conn, sku) for sku in args.skus]
    if args.kind == "bin":
        return [found for where in args.places for found in labels.bin_labels(conn, where)]
    return [labels.lot_label(conn, args.sku, args.lot)]


def run_label(ctx: Context, args: argparse.Namespace) -> int:
    found = _labels(ctx, args)
    printed = labels.render(found, args.format, args.copies)
    if not args.out:
        ctx.out.write(printed)
        return 0
    try:
        with open(args.out, "w", encoding="utf-8", newline="\n") as stream:
            stream.write(printed)
    except OSError as error:
        raise StockError("cannot write %s: %s" % (args.out, error.strerror or error))
    ctx.say("wrote %s to %s" % (text.plural(len(found) * args.copies, "label"), args.out))
    return 0
