"""`stock item ...` and `stock supplier ...`: the catalogue."""

from __future__ import annotations

import argparse

import tabletext

from ..errors import UsageError
from ..repo import items as item_repo
from ..repo import stock as stock_repo
from ..repo import suppliers as supplier_repo
from ..reports import output
from ..reports.fields import Field
from ..services import catalog
from ..util import decimals, text
from .context import Context

LIST_HEADERS = ("sku", "name", "category", "unit", "supplier", "on_hand")
SUPPLIER_FIELDS = (Field("code"), Field("name"), Field("email"), Field("lead_days", "int"))


def register(commands: argparse._SubParsersAction) -> None:
    item = commands.add_parser("item", help="add, list, show and change items")
    actions = item.add_subparsers(dest="action", metavar="ACTION", parser_class=type(item))
    actions.required = True

    add = actions.add_parser("add", help="add an item")
    add.add_argument("sku")
    add.add_argument("--name", required=True)
    add.add_argument("--category", required=True)
    add.add_argument("--unit", default="ea")
    add.add_argument("--supplier")
    add.add_argument("--cost", default="0", help="the unit cost")
    add.add_argument("--reorder-point", default="0")
    add.add_argument("--reorder-qty", default="0")
    add.set_defaults(run=run_add)

    listing = actions.add_parser("list", help="list items with what is on hand")
    listing.add_argument("--category")
    listing.add_argument("--supplier")
    listing.add_argument("--all", action="store_true", help="include retired items")
    listing.set_defaults(run=run_list)

    show = actions.add_parser("show", help="show one item and where its stock is")
    show.add_argument("sku")
    show.set_defaults(run=run_show)

    edit = actions.add_parser("edit", help="change an item's fields")
    edit.add_argument("sku")
    edit.add_argument("--name")
    edit.add_argument("--category")
    edit.add_argument("--unit")
    edit.add_argument("--supplier", help="a supplier code, or '' for none")
    edit.add_argument("--cost")
    edit.add_argument("--reorder-point")
    edit.add_argument("--reorder-qty")
    edit.set_defaults(run=run_edit)

    retire = actions.add_parser("retire", help="retire an item that holds no stock")
    retire.add_argument("sku")
    retire.set_defaults(run=run_retire)

    supplier = commands.add_parser("supplier", help="add and list suppliers")
    supplier_actions = supplier.add_subparsers(dest="action", metavar="ACTION", parser_class=type(supplier))
    supplier_actions.required = True
    add_supplier = supplier_actions.add_parser("add", help="add a supplier")
    add_supplier.add_argument("code")
    add_supplier.add_argument("--name", required=True)
    add_supplier.add_argument("--email")
    add_supplier.add_argument("--lead-days")
    add_supplier.set_defaults(run=run_add_supplier)
    list_suppliers = supplier_actions.add_parser("list", help="list suppliers")
    list_suppliers.set_defaults(run=run_list_suppliers)


def run_add(ctx: Context, args: argparse.Namespace) -> int:
    item = catalog.add_item(ctx.db(), args.sku, args.name, args.category, unit=args.unit, supplier=args.supplier,
                            unit_cost=args.cost, reorder_point=args.reorder_point, reorder_qty=args.reorder_qty)
    ctx.say("added %s (%s)" % (item.sku, item.name))
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    category = text.name(args.category, "category").lower() if args.category else None
    supplier = text.code(args.supplier, "supplier") if args.supplier else None
    held = stock_repo.totals(conn)
    rows = [[item.sku, item.name if item.active else item.name + " (retired)", item.category, item.unit,
             item.supplier, held.get(item.sku, 0)]
            for item in item_repo.listing(conn, category=category, supplier=supplier, include_retired=args.all)]
    table = tabletext.Table.from_rows(LIST_HEADERS, rows)
    print(tabletext.render(table), file=ctx.out)
    return 0


def run_show(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    item = item_repo.get(conn, text.sku(args.sku))
    levels = stock_repo.levels(conn, sku=item.sku)
    on_hand = sum(level.qty for level in levels)
    lines = [
        ("sku", item.sku),
        ("name", item.name),
        ("category", item.category),
        ("unit", item.unit),
        ("supplier", item.supplier or "-"),
        ("unit cost", decimals.places(item.unit_cost, 4)),
        ("reorder at", "%d (order %d)" % (item.reorder_point, item.reorder_qty)),
        ("status", "active" if item.active else "retired"),
        ("on hand", "%d %s" % (on_hand, item.unit)),
        ("value", decimals.places(decimals.line_value(on_hand, item.unit_cost), ctx.decimals)),
    ]
    width = max(len(label) for label, _ in lines)
    for label, value in lines:
        ctx.say("%s  %s" % ((label + ":").ljust(width + 1), value))
    for level in levels:
        ctx.say("  %-16s %8d" % (level.location, level.qty))
    return 0


def run_edit(ctx: Context, args: argparse.Namespace) -> int:
    changes = {}
    for option, field in (("name", "name"), ("category", "category"), ("unit", "unit"), ("supplier", "supplier"),
                          ("cost", "unit_cost"), ("reorder_point", "reorder_point"), ("reorder_qty", "reorder_qty")):
        value = getattr(args, option)
        if value is not None:
            changes[field] = value
    if not changes:
        raise UsageError("nothing to change: give at least one of --name, --category, --unit, --supplier, --cost, "
                         "--reorder-point, --reorder-qty")
    item = catalog.edit_item(ctx.db(), args.sku, changes)
    ctx.say("changed %s: %s" % (item.sku, ", ".join(sorted(changes))))
    return 0


def run_retire(ctx: Context, args: argparse.Namespace) -> int:
    item = catalog.retire_item(ctx.db(), args.sku)
    ctx.say("retired %s" % item.sku)
    return 0


def run_add_supplier(ctx: Context, args: argparse.Namespace) -> int:
    supplier = catalog.add_supplier(ctx.db(), args.code, args.name, email=args.email, lead_days=args.lead_days)
    ctx.say("added supplier %s (%s)" % (supplier.code, supplier.name))
    return 0


def run_list_suppliers(ctx: Context, args: argparse.Namespace) -> int:
    rows = [{"code": found.code, "name": found.name, "email": found.email, "lead_days": found.lead_days}
            for found in supplier_repo.listing(ctx.db())]
    output.write_table(ctx.out, SUPPLIER_FIELDS, rows)
    return 0
