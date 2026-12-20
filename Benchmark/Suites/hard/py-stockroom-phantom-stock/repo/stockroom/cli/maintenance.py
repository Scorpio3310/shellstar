"""`stock stocktake ...` and `stock check`: counting a whole warehouse, and checking the database."""

from __future__ import annotations

import argparse

from ..errors import StockError
from ..services import audit, stocktake
from ..util import text
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    take = commands.add_parser("stocktake", help="count a whole warehouse from a printed sheet")
    actions = take.add_subparsers(dest="action", metavar="ACTION", parser_class=type(take))
    actions.required = True
    sheet = actions.add_parser("sheet", help="write a count sheet (CSV) for a warehouse")
    sheet.add_argument("warehouse")
    sheet.add_argument("--out", metavar="FILE", help="write to FILE instead of standard output")
    sheet.set_defaults(run=run_sheet)
    post = actions.add_parser("post", help="book the counts on a filled-in sheet")
    post.add_argument("file")
    post.add_argument("--dry-run", action="store_true", help="check the sheet and say what would change")
    post.set_defaults(run=run_post)

    check = commands.add_parser("check", help="check the stock levels against the movements ledger")
    check.set_defaults(run=run_check)


def run_sheet(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    if not args.out:
        stocktake.write_sheet(conn, args.warehouse, ctx.out)
        return 0
    try:
        with open(args.out, "w", newline="", encoding="utf-8") as stream:
            count = stocktake.write_sheet(conn, args.warehouse, stream)
    except OSError as error:
        raise StockError("cannot write %s: %s" % (args.out, error.strerror or error))
    ctx.say("wrote a sheet of %s to %s" % (text.plural(count, "row"), args.out))
    return 0


def run_post(ctx: Context, args: argparse.Namespace) -> int:
    outcome = stocktake.post(ctx.db(), args.file, ctx.config, dry_run=args.dry_run)
    verb = "would post" if args.dry_run else "posted"
    ctx.say("%s %s (%d not counted); %s, net %+d" % (verb, text.plural(outcome.counted, "count"), outcome.skipped,
                                                     text.plural(len(outcome.variances), "variance"), outcome.net))
    for result in outcome.variances:
        ctx.say("  %-12s %-12s %+d" % (result.location, result.sku, result.variance))
    return 0


def run_check(ctx: Context, args: argparse.Namespace) -> int:
    problems = audit.check(ctx.db(), ctx.config)
    for problem in problems:
        ctx.say(str(problem))
    if problems:
        ctx.warn("%s found" % text.plural(len(problems), "problem"))
        return 1
    ctx.say("ok: the stock levels match the movements ledger")
    return 0
