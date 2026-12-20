"""`stock reorder add|list|remove`: an item's reorder point and quantity for a season."""

from __future__ import annotations

import argparse

from ..errors import UsageError
from ..reports import output
from ..reports.fields import Field
from ..services import seasons
from .context import Context

COLUMNS = (Field("id", "int"), Field("sku"), Field("from"), Field("until"), Field("reorder_point", "int"),
           Field("reorder_qty", "int"))


def register(commands: argparse._SubParsersAction) -> None:
    reorder = commands.add_parser("reorder", help="seasonal reorder points")
    sub = reorder.add_subparsers(dest="action", metavar="ACTION", parser_class=type(reorder))
    sub.required = True
    add = sub.add_parser("add", help="a reorder point and quantity for a season")
    add.add_argument("sku")
    add.add_argument("--from", dest="first", required=True)
    add.add_argument("--until", dest="last", required=True)
    add.add_argument("--point", required=True)
    add.add_argument("--qty", required=True)
    add.set_defaults(run=added)
    listing = sub.add_parser("list", help="the seasons, by SKU and first day")
    listing.add_argument("sku", nargs="?")
    listing.add_argument("--format", choices=output.FORMATS, default="table")
    listing.set_defaults(run=listed)
    remove = sub.add_parser("remove", help="drop a season")
    remove.add_argument("number")
    remove.set_defaults(run=removed)


def added(ctx: Context, args: argparse.Namespace) -> int:
    season = seasons.add(ctx.db(), args.sku, args.first, args.last, args.point, args.qty)
    ctx.say("added rule {0.number} for {0.sku}: {0.first} to {0.last}, reorder at {0.point} (order {0.qty})"
            .format(season))
    return 0


def listed(ctx: Context, args: argparse.Namespace) -> int:
    rows = [{"id": s.number, "sku": s.sku, "from": s.first.isoformat(), "until": s.last.isoformat(),
             "reorder_point": s.point, "reorder_qty": s.qty} for s in seasons.listing(ctx.db(), args.sku)]
    if rows or args.format != "table":
        output.write(ctx.out, args.format, COLUMNS, rows, ctx.decimals)
    else:
        ctx.say("no reorder rules")
    return 0


def removed(ctx: Context, args: argparse.Namespace) -> int:
    if not args.number.isdigit():
        raise UsageError("a rule is given by its number, not %r" % args.number)
    season = seasons.remove(ctx.db(), int(args.number))
    ctx.say("removed rule %d for %s" % (season.number, season.sku))
    return 0
