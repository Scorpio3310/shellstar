"""`stock receive`, `ship`, `move`, `adjust` and `count`: changing what the bins hold."""

from __future__ import annotations

import argparse

from ..services import inventory
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    receive = commands.add_parser("receive", help="receive units into a bin")
    receive.add_argument("sku")
    receive.add_argument("qty")
    receive.add_argument("--to", required=True, metavar="WAREHOUSE/BIN")
    receive.add_argument("--cost", help="the unit price paid; updates the item's average cost")
    receive.add_argument("--ref", help="a purchase order or delivery note")
    receive.add_argument("--note")
    receive.set_defaults(run=run_receive)

    ship = commands.add_parser("ship", help="ship units out of a bin")
    ship.add_argument("sku")
    ship.add_argument("qty")
    ship.add_argument("--from", required=True, dest="source", metavar="WAREHOUSE/BIN")
    ship.add_argument("--ref", help="an order number")
    ship.add_argument("--note")
    ship.set_defaults(run=run_ship)

    move = commands.add_parser("move", help="move units from one bin to another")
    move.add_argument("sku")
    move.add_argument("qty")
    move.add_argument("--from", required=True, dest="source", metavar="WAREHOUSE/BIN")
    move.add_argument("--to", required=True, metavar="WAREHOUSE/BIN")
    move.add_argument("--note")
    move.set_defaults(run=run_move)

    adjust = commands.add_parser("adjust", help="set what a bin holds of an item, with a reason")
    adjust.add_argument("sku")
    adjust.add_argument("qty", help="the new level")
    adjust.add_argument("--bin", required=True, metavar="WAREHOUSE/BIN")
    adjust.add_argument("--reason", required=True)
    adjust.set_defaults(run=run_adjust)

    count = commands.add_parser("count", help="record a cycle count of one item in one bin")
    count.add_argument("sku")
    count.add_argument("qty", help="what was counted")
    count.add_argument("--bin", required=True, metavar="WAREHOUSE/BIN")
    count.set_defaults(run=run_count)


def run_receive(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.receive(ctx.db(), args.sku, args.qty, args.to, unit_cost=args.cost, reference=args.ref,
                             note=args.note, costing_method=ctx.config["stock.costing"])
    ctx.say("received %d %s into %s" % (done.qty, done.sku, done.target))
    return 0


def run_ship(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.ship(ctx.db(), args.sku, args.qty, args.source, reference=args.ref, note=args.note,
                          allow_negative=ctx.config["stock.allow_negative"])
    ctx.say("shipped %d %s from %s" % (done.qty, done.sku, done.source))
    return 0


def run_move(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.move(ctx.db(), args.sku, args.qty, args.source, args.to, note=args.note)
    ctx.say("moved %d %s from %s to %s" % (done.qty, done.sku, done.source, done.target))
    return 0


def run_adjust(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.adjust(ctx.db(), args.sku, args.bin, args.qty, reason=args.reason)
    if done is None:
        ctx.say("no change: %s already holds %s of %s" % (args.bin.upper(), args.qty, args.sku.upper()))
    else:
        sign = "+" if done.target is not None else "-"
        ctx.say("adjusted %s in %s by %s%d" % (done.sku, done.target or done.source, sign, done.qty))
    return 0


def run_count(ctx: Context, args: argparse.Namespace) -> int:
    result = inventory.count(ctx.db(), args.sku, args.bin, args.qty)
    variance = "no variance" if result.variance == 0 else "variance %+d" % result.variance
    ctx.say("counted %d %s in %s (expected %d, %s)" % (result.counted, result.sku, result.location, result.expected,
                                                      variance))
    return 0
