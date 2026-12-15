"""`stock report`, `valuation`, `movements` and `low-stock`: reading the stockroom."""

from __future__ import annotations

import argparse
from typing import Optional

from ..errors import UsageError
from ..model import KINDS
from ..repo import locations as location_repo
from ..reports import fields, levels, low_stock, movements, output, valuation
from ..util import dates, decimals, text
from .context import Context


def limit_value(value: str) -> int:
    """argparse type for --limit: a whole number, zero or more (zero means no limit)."""
    try:
        number = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError("not a whole number: %r" % value)
    if number < 0:
        raise argparse.ArgumentTypeError("must be zero or more: %d" % number)
    return number


def _format_option(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--format", choices=output.FORMATS, default="table",
                        help="table for people (default), csv for spreadsheets, json for scripts")


def register(commands: argparse._SubParsersAction) -> None:
    report = commands.add_parser("report", help="stock levels: one row per item and bin")
    report.add_argument("--warehouse", help="only this warehouse")
    report.add_argument("--category", help="only items of this category")
    report.add_argument("--supplier", help="only items from this supplier")
    report.add_argument("--columns", help="comma-separated fields to show (default: the config's report.columns); "
                                          "fields: " + ", ".join(fields.FIELDS))
    report.add_argument("--sort", metavar="FIELD", help="sort by this field (default: the config's report.sort)")
    report.add_argument("--desc", action="store_true", help="sort largest or Z first")
    report.add_argument("--limit", type=limit_value, metavar="N", help="show at most N rows; 0 for all")
    report.add_argument("--group-by", metavar="FIELD",
                        help="one row per value of this text field, with the sums of qty and value")
    _format_option(report)
    report.set_defaults(run=run_report)

    value = commands.add_parser("valuation", help="what the stock is worth, item by item")
    value.add_argument("--warehouse", help="only this warehouse")
    value.add_argument("--category", help="only items of this category")
    _format_option(value)
    value.set_defaults(run=run_valuation)

    ledger = commands.add_parser("movements", help="the movements ledger")
    ledger.add_argument("--sku")
    ledger.add_argument("--kind", action="append", choices=KINDS, default=[], help="may be repeated")
    ledger.add_argument("--since", metavar="DATE", help="from this day on (YYYY-MM-DD, today, yesterday)")
    ledger.add_argument("--until", metavar="DATE", help="up to and including this day")
    ledger.add_argument("--warehouse", help="only movements into or out of this warehouse")
    ledger.add_argument("--limit", type=limit_value, metavar="N", help="show the first N movements")
    _format_option(ledger)
    ledger.set_defaults(run=run_movements)

    low = commands.add_parser("low-stock", help="items at or below their reorder point, with what to order")
    low.add_argument("--supplier")
    low.add_argument("--warehouse", help="count only stock in this warehouse")
    _format_option(low)
    low.set_defaults(run=run_low_stock)


def _warehouse(ctx: Context, value: Optional[str]) -> Optional[str]:
    if not value:
        return None
    return location_repo.get_warehouse(ctx.db(), text.code(value, "warehouse")).code


def _category(value: Optional[str]) -> Optional[str]:
    return text.name(value, "category").lower() if value else None


def _supplier(value: Optional[str]) -> Optional[str]:
    return text.code(value, "supplier") if value else None


def run_grouped_report(ctx: Context, args: argparse.Namespace) -> int:
    by = fields.field(args.group_by)
    if by.numeric:
        raise UsageError("cannot group by %s" % by.name)
    if args.columns is not None:
        raise UsageError("--columns cannot be used with --group-by")
    shown = levels.group_fields(by)
    # report.sort names a row field; groups sort by their own name unless --sort says otherwise.
    sort = args.sort if args.sort is not None else by.name
    fields.field(sort)
    if sort not in shown:
        raise UsageError("cannot sort groups by %s" % sort)
    limit = args.limit if args.limit is not None else ctx.config["report.limit"]
    found = levels.rows(ctx.db(), warehouse=_warehouse(ctx, args.warehouse), category=_category(args.category),
                        supplier=_supplier(args.supplier))
    groups = levels.group(found, by)
    groups.sort(key=lambda row: shown[sort].sort_key(row[sort]))
    if args.desc:
        groups.reverse()
    if limit:
        groups = groups[:limit]
    output.write(ctx.out, args.format, tuple(shown.values()), groups, ctx.decimals)
    return 0


def run_report(ctx: Context, args: argparse.Namespace) -> int:
    if args.group_by is not None:
        return run_grouped_report(ctx, args)
    names = text.split_list(args.columns) if args.columns is not None else list(ctx.config["report.columns"])
    shown = fields.lookup(names)
    sort = args.sort if args.sort is not None else ctx.config["report.sort"]
    fields.field(sort)
    limit = args.limit if args.limit is not None else ctx.config["report.limit"]
    found = levels.rows(ctx.db(), warehouse=_warehouse(ctx, args.warehouse), category=_category(args.category),
                        supplier=_supplier(args.supplier))
    found = levels.select(found, sort=sort, desc=args.desc, limit=limit)
    output.write(ctx.out, args.format, shown, found, ctx.decimals)
    return 0


def run_valuation(ctx: Context, args: argparse.Namespace) -> int:
    found = valuation.rows(ctx.db(), warehouse=_warehouse(ctx, args.warehouse), category=_category(args.category))
    output.write(ctx.out, args.format, valuation.FIELDS, found, ctx.decimals)
    if args.format == "table":
        ctx.say("total value: %s %s" % (decimals.places(valuation.total(found), ctx.decimals),
                                        ctx.config["display.currency"]))
    return 0


def run_movements(ctx: Context, args: argparse.Namespace) -> int:
    since = dates.start_of(dates.parse_date(args.since, "since")) if args.since else None
    until = dates.end_of(dates.parse_date(args.until, "until")) if args.until else None
    date_format = None if args.format == "json" else ctx.config["display.date_format"]
    found = movements.rows(ctx.db(), sku=text.sku(args.sku) if args.sku else None, kinds=args.kind, since=since,
                           until=until, warehouse=_warehouse(ctx, args.warehouse), limit=args.limit,
                           date_format=date_format)
    output.write(ctx.out, args.format, movements.FIELDS, found, ctx.decimals)
    return 0


def run_low_stock(ctx: Context, args: argparse.Namespace) -> int:
    found = low_stock.rows(ctx.db(), ctx.config, supplier=_supplier(args.supplier),
                           warehouse=_warehouse(ctx, args.warehouse))
    if not found and args.format == "table":
        ctx.say("nothing to reorder")
        return 0
    output.write(ctx.out, args.format, low_stock.FIELDS, found, ctx.decimals)
    return 0
