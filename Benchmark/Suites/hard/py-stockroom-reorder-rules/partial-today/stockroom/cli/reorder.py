"""`stock reorder ...`: seasonal reorder rules, which replace an item's reorder point and quantity for a while."""

from __future__ import annotations

import argparse

from ..errors import ValidationError
from ..reports import output
from ..reports.fields import Field
from ..services import reorder
from .context import Context
from .reports import _format_option

FIELDS = (
    Field("id", "int"),
    Field("sku"),
    Field("from"),
    Field("until"),
    Field("reorder_point", "int"),
    Field("reorder_qty", "int"),
)


def register(commands: argparse._SubParsersAction) -> None:
    rules = commands.add_parser("reorder", help="seasonal reorder rules: add, list, remove")
    actions = rules.add_subparsers(dest="action", metavar="ACTION", parser_class=type(rules))
    actions.required = True

    add = actions.add_parser("add", help="give an item another reorder point and quantity for a while")
    add.add_argument("sku")
    add.add_argument("--from", dest="starts_on", required=True, metavar="DATE", help="the first day (YYYY-MM-DD)")
    add.add_argument("--until", dest="ends_on", required=True, metavar="DATE", help="the last day (YYYY-MM-DD)")
    add.add_argument("--point", required=True, help="the reorder point while the rule is in effect")
    add.add_argument("--qty", required=True, help="the reorder quantity while the rule is in effect")
    add.set_defaults(run=run_add)

    listing = actions.add_parser("list", help="the rules, by SKU and start")
    listing.add_argument("sku", nargs="?")
    _format_option(listing)
    listing.set_defaults(run=run_list)

    remove = actions.add_parser("remove", help="remove a rule")
    remove.add_argument("id")
    remove.set_defaults(run=run_remove)


def run_add(ctx: Context, args: argparse.Namespace) -> int:
    rule = reorder.add_rule(ctx.db(), args.sku, args.starts_on, args.ends_on, args.point, args.qty)
    ctx.say("added rule %d for %s: %s to %s, reorder at %d (order %d)" % (
        rule.id, rule.sku, rule.starts_on, rule.ends_on, rule.reorder_point, rule.reorder_qty))
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    found = [{"id": rule.id, "sku": rule.sku, "from": rule.starts_on, "until": rule.ends_on,
              "reorder_point": rule.reorder_point, "reorder_qty": rule.reorder_qty}
             for rule in reorder.rules(ctx.db(), args.sku)]
    if not found and args.format == "table":
        ctx.say("no reorder rules")
        return 0
    output.write(ctx.out, args.format, FIELDS, found, ctx.decimals)
    return 0


def run_remove(ctx: Context, args: argparse.Namespace) -> int:
    try:
        number = int(args.id.strip())
    except ValueError:
        raise ValidationError("not a rule number: %r" % args.id, "id")
    rule = reorder.remove_rule(ctx.db(), number)
    ctx.say("removed rule %d for %s" % (rule.id, rule.sku))
    return 0
