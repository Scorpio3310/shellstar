"""`stock import` and `stock export`: CSV in and out, and the handhelds' scans in."""

from __future__ import annotations

import argparse
import sys

from .. import exporting, importer
from ..errors import StockError
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    load = commands.add_parser("import", help="import items, stock or a price list from a CSV file")
    kinds = load.add_subparsers(dest="kind", metavar="KIND", parser_class=type(load))
    kinds.required = True
    items = kinds.add_parser("items", help="items: sku, name, category[, unit, supplier, unit_cost, ...]")
    items.add_argument("file")
    items.add_argument("--update", action="store_true", help="change items that already exist")
    items.add_argument("--dry-run", action="store_true", help="check the file and say what would change")
    items.set_defaults(run=run_import_items)
    stock = kinds.add_parser("stock", help="stock: sku, location, qty[, unit_cost, reference, lot, expires]")
    stock.add_argument("file")
    stock.add_argument("--dry-run", action="store_true", help="check the file and say what would change")
    stock.set_defaults(run=run_import_stock)
    prices = kinds.add_parser("prices", help="a price list: supplier, sku, price[, pack, supplier_sku]")
    prices.add_argument("file")
    prices.add_argument("--replace", action="store_true",
                        help="the file is each of its suppliers' whole list: remove the lines it does not have")
    prices.add_argument("--dry-run", action="store_true", help="check the file and say what would change")
    prices.set_defaults(run=run_import_prices)
    scans = kinds.add_parser("scans", help="the handhelds' scans: JSON Lines files, one scan a line")
    scans.add_argument("files", nargs="+", metavar="FILE")
    scans.add_argument("--dry-run", action="store_true", help="check the files and say what would be booked")
    scans.set_defaults(run=run_import_scans)

    dump = commands.add_parser("export", help="export items, stock or movements as CSV")
    dump.add_argument("kind", choices=exporting.KINDS)
    dump.add_argument("--out", metavar="FILE", help="write to FILE instead of standard output")
    dump.set_defaults(run=run_export)


def run_import_items(ctx: Context, args: argparse.Namespace) -> int:
    outcome = importer.import_items(ctx.db(), args.file, ctx.config, update=args.update, dry_run=args.dry_run)
    verb = "would import" if args.dry_run else "imported"
    ctx.say("%s %d items (%d new, %d updated)" % (verb, outcome.total, len(outcome.added), len(outcome.updated)))
    return 0


def run_import_stock(ctx: Context, args: argparse.Namespace) -> int:
    count = importer.import_stock(ctx.db(), args.file, ctx.config, dry_run=args.dry_run)
    ctx.say("%s %d rows" % ("would receive" if args.dry_run else "received", count))
    return 0


def run_import_prices(ctx: Context, args: argparse.Namespace) -> int:
    outcome = importer.import_prices(ctx.db(), args.file, ctx.config, replace=args.replace, dry_run=args.dry_run)
    verb = "would import" if args.dry_run else "imported"
    removed = ", %d removed" % len(outcome.removed) if args.replace else ""
    ctx.say("%s %d prices (%d new, %d changed%s)" % (verb, outcome.total, len(outcome.added), len(outcome.changed),
                                                     removed))
    return 0


def run_import_scans(ctx: Context, args: argparse.Namespace) -> int:
    count = importer.import_scans(ctx.db(), args.files, ctx.config, dry_run=args.dry_run)
    files = len(args.files)
    ctx.say("%s %d scan%s from %d file%s" % ("would book" if args.dry_run else "booked", count,
                                            "" if count == 1 else "s", files, "" if files == 1 else "s"))
    return 0


def run_export(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    if args.out:
        try:
            with open(args.out, "w", newline="", encoding="utf-8") as stream:
                count = exporting.export(conn, args.kind, stream)
        except OSError as error:
            raise StockError("cannot write %s: %s" % (args.out, error.strerror or error))
        print("exported %d %s to %s" % (count, args.kind, args.out), file=ctx.err)
    else:
        exporting.export(conn, args.kind, ctx.out if ctx.out is not None else sys.stdout)
    return 0
