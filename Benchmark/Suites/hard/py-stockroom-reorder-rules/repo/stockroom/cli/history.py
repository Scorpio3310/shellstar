"""`stock history SKU`: one item's movements with the balance after each."""

from __future__ import annotations

import argparse

from ..errors import UsageError
from ..model import Location
from ..repo import items as item_repo
from ..repo import locations as location_repo
from ..reports import history, output
from ..util import dates, text
from .context import Context
from .reports import _format_option, _warehouse, limit_value


def register(commands: argparse._SubParsersAction) -> None:
    item = commands.add_parser("history", help="one item's movements, with the balance after each")
    item.add_argument("sku")
    item.add_argument("--warehouse", help="the balance in this warehouse, and only its movements")
    item.add_argument("--bin", metavar="WAREHOUSE/BIN", help="the balance in this bin, and only its movements")
    item.add_argument("--since", metavar="DATE", help="show movements from this day on (YYYY-MM-DD, today, yesterday)")
    item.add_argument("--last", type=limit_value, metavar="N", help="show only the last N movements")
    _format_option(item)
    item.set_defaults(run=run_history)


def _scope(ctx: Context, args: argparse.Namespace) -> history.Scope:
    if args.warehouse and args.bin:
        raise UsageError("give --warehouse or --bin, not both")
    if args.bin:
        place = Location.parse(args.bin, "bin")
        location_repo.get_bin(ctx.db(), place)
        return history.Scope(location=place)
    return history.Scope(warehouse=_warehouse(ctx, args.warehouse))


def run_history(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    item = item_repo.get(conn, text.sku(args.sku))
    scope = _scope(ctx, args)
    since = dates.start_of(dates.parse_date(args.since, "since")) if args.since else None
    date_format = None if args.format == "json" else ctx.config["display.date_format"]
    found = history.history(conn, item.sku, scope=scope, since=since, last=args.last, date_format=date_format)
    output.write(ctx.out, args.format, history.fields(found.with_lots), found.rows, ctx.decimals)
    if args.format == "table":
        where = scope.location or scope.warehouse
        ctx.say("on hand%s: %d %s" % (" in %s" % where if where else "", found.balance, item.unit))
    return 0
