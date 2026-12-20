"""`stock price ...`: suppliers' price lists. `stock import prices` loads one from CSV."""

from __future__ import annotations

import argparse

from ..reports import output
from ..reports import prices as price_report
from ..services import prices
from ..util import decimals, text
from .context import Context
from .reports import _format_option


def register(commands: argparse._SubParsersAction) -> None:
    price = commands.add_parser("price", help="suppliers' price lists: set, remove, list")
    actions = price.add_subparsers(dest="action", metavar="ACTION", parser_class=type(price))
    actions.required = True

    put = actions.add_parser("set", help="set what a supplier charges for an item")
    put.add_argument("supplier")
    put.add_argument("sku")
    put.add_argument("price", help="per unit of the item")
    put.add_argument("--pack", default="1", help="the supplier sells it in packs of this many (default: 1)")
    put.add_argument("--supplier-sku", help="the supplier's own code for it")
    put.set_defaults(run=run_set)

    remove = actions.add_parser("remove", help="take an item off a supplier's price list")
    remove.add_argument("supplier")
    remove.add_argument("sku")
    remove.set_defaults(run=run_remove)

    listing = actions.add_parser("list", help="price lists, with how each price compares with the unit cost")
    listing.add_argument("--supplier")
    listing.add_argument("--sku", help="one item: every supplier's price, cheapest first")
    _format_option(listing)
    listing.set_defaults(run=run_list)


def run_set(ctx: Context, args: argparse.Namespace) -> int:
    line = prices.set_price(ctx.db(), args.supplier, args.sku, args.price, pack=args.pack,
                            supplier_sku=args.supplier_sku)
    pack = " in packs of %d" % line.pack if line.pack > 1 else ""
    ctx.say("%s sells %s at %s%s" % (line.supplier, line.sku, decimals.places(line.price, 4), pack))
    return 0


def run_remove(ctx: Context, args: argparse.Namespace) -> int:
    prices.remove(ctx.db(), args.supplier, args.sku)
    ctx.say("%s no longer lists %s" % (text.code(args.supplier, "supplier"), text.sku(args.sku)))
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    found = price_report.rows(ctx.db(), supplier=text.code(args.supplier, "supplier") if args.supplier else None,
                              sku=text.sku(args.sku) if args.sku else None)
    output.write(ctx.out, args.format, price_report.FIELDS, found, ctx.decimals)
    return 0
