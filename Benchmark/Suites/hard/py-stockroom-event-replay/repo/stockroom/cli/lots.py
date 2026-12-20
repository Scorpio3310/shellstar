"""`stock lot ...` and `stock expiring`: lots of the items that track them, and what is about to expire."""

from __future__ import annotations

import argparse

from ..errors import UsageError
from ..repo import items as item_repo
from ..reports import lots as lot_report
from ..reports import output
from ..services import lots
from ..util import decimals, text
from .context import Context
from .reports import _format_option, _warehouse


def _days(value: str) -> int:
    """argparse type for --within: a whole number of days, zero or more."""
    try:
        number = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("not a whole number: %r" % value)
    if number < 0:
        raise argparse.ArgumentTypeError("must be zero or more: %d" % number)
    return number


def register(commands: argparse._SubParsersAction) -> None:
    lot = commands.add_parser("lot", help="track lots (batches with an expiry date) of an item, and list them")
    actions = lot.add_subparsers(dest="action", metavar="ACTION", parser_class=type(lot))
    actions.required = True

    track = actions.add_parser("track", help="start tracking an item's lots")
    track.add_argument("sku")
    track.add_argument("--lot", help="the lot the stock it already holds belongs to")
    track.add_argument("--expires", metavar="DATE", help="that lot's expiry date")
    track.set_defaults(run=run_track)

    untrack = actions.add_parser("untrack", help="stop tracking an item's lots")
    untrack.add_argument("sku")
    untrack.set_defaults(run=run_untrack)

    listing = actions.add_parser("list", help="what each bin holds of each lot, first expiry first")
    listing.add_argument("sku", nargs="?")
    listing.add_argument("--warehouse", help="only this warehouse")
    _format_option(listing)
    listing.set_defaults(run=run_list)

    expiring = commands.add_parser("expiring", help="lots past their date or expiring soon, with their value")
    expiring.add_argument("--within", type=_days, default=lot_report.DEFAULT_DAYS, metavar="DAYS",
                          help="lots that expire within DAYS days (default: %d)" % lot_report.DEFAULT_DAYS)
    expiring.add_argument("--warehouse", help="only this warehouse")
    _format_option(expiring)
    expiring.set_defaults(run=run_expiring)


def run_track(ctx: Context, args: argparse.Namespace) -> int:
    if args.expires and not args.lot:
        raise UsageError("--expires goes with --lot")
    item = lots.track(ctx.db(), args.sku, lot=args.lot, expires=args.expires)
    if args.lot:
        ctx.say("%s tracks lots; its stock on hand is lot %s" % (item.sku, text.lot(args.lot)))
    else:
        ctx.say("%s tracks lots" % item.sku)
    return 0


def run_untrack(ctx: Context, args: argparse.Namespace) -> int:
    item = lots.untrack(ctx.db(), args.sku)
    ctx.say("%s no longer tracks lots" % item.sku)
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    sku = item_repo.get(conn, text.sku(args.sku)).sku if args.sku else None
    found = lot_report.lot_rows(conn, sku=sku, warehouse=_warehouse(ctx, args.warehouse))
    output.write(ctx.out, args.format, lot_report.LOT_FIELDS, found, ctx.decimals)
    return 0


def run_expiring(ctx: Context, args: argparse.Namespace) -> int:
    found = lot_report.expiring_rows(ctx.db(), within=args.within, warehouse=_warehouse(ctx, args.warehouse))
    if not found and args.format == "table":
        ctx.say("nothing expires within %s" % text.plural(args.within, "day"))
        return 0
    output.write(ctx.out, args.format, lot_report.EXPIRING_FIELDS, found, ctx.decimals)
    if args.format == "table":
        ctx.say("total value: %s %s" % (decimals.places(lot_report.total(found), ctx.decimals),
                                        ctx.config["display.currency"]))
    return 0
