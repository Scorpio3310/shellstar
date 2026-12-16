"""`stock warehouse ...` and `stock bin ...`: where stock is kept."""

from __future__ import annotations

import argparse

import tabletext

from ..repo import locations as location_repo
from ..repo import stock as stock_repo
from ..services import catalog
from ..util import text
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    warehouse = commands.add_parser("warehouse", help="add and list warehouses")
    actions = warehouse.add_subparsers(dest="action", metavar="ACTION", parser_class=type(warehouse))
    actions.required = True
    add = actions.add_parser("add", help="add a warehouse")
    add.add_argument("code")
    add.add_argument("--name", required=True)
    add.set_defaults(run=run_add_warehouse)
    listing = actions.add_parser("list", help="list warehouses with how many bins they have")
    listing.set_defaults(run=run_list_warehouses)

    bin_parser = commands.add_parser("bin", help="add and list bins")
    bin_actions = bin_parser.add_subparsers(dest="action", metavar="ACTION", parser_class=type(bin_parser))
    bin_actions.required = True
    add_bin = bin_actions.add_parser("add", help="add a bin: WAREHOUSE/BIN")
    add_bin.add_argument("location")
    add_bin.add_argument("--note")
    add_bin.set_defaults(run=run_add_bin)
    list_bins = bin_actions.add_parser("list", help="list bins with what they hold, in walking order")
    list_bins.add_argument("--warehouse")
    list_bins.add_argument("--aisle", help="only this aisle's bins")
    list_bins.set_defaults(run=run_list_bins)


def run_add_warehouse(ctx: Context, args: argparse.Namespace) -> int:
    warehouse = catalog.add_warehouse(ctx.db(), args.code, args.name)
    ctx.say("added warehouse %s (%s)" % (warehouse.code, warehouse.name))
    return 0


def run_list_warehouses(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    counts = location_repo.bin_counts(conn)
    table = tabletext.Table([tabletext.Column("code"), tabletext.Column("name"),
                             tabletext.Column("bins", align="right")])
    for warehouse in location_repo.warehouses(conn):
        table.add_row([warehouse.code, warehouse.name, counts.get(warehouse.code, 0)])
    print(tabletext.render(table, style="simple"), file=ctx.out)
    return 0


def run_add_bin(ctx: Context, args: argparse.Namespace) -> int:
    added = catalog.add_bin(ctx.db(), args.location, args.note)
    ctx.say("added bin %s" % added.location)
    return 0


def run_list_bins(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    warehouse = None
    if args.warehouse:
        warehouse = location_repo.get_warehouse(conn, text.code(args.warehouse, "warehouse")).code
    contents = stock_repo.bin_contents(conn, warehouse)
    table = tabletext.Table([tabletext.Column("bin"), tabletext.Column("items", align="right"),
                             tabletext.Column("units", align="right"), tabletext.Column("note")])
    for found in location_repo.bins(conn, warehouse, args.aisle):
        held, units = contents.get((found.warehouse, found.code), (0, 0))
        table.add_row([str(found.location), held, units, found.note])
    print(tabletext.render(table, style="simple"), file=ctx.out)
    return 0
