"""`stock receive`, `ship`, `move`, `adjust` and `count`: changing what the bins hold. Items that track lots take
`--lot`; shipping and moving them without one picks lots first expiry, first out."""

from __future__ import annotations

import argparse

from typing import Sequence

from ..model import Movement
from ..services import inventory, lots
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    receive = commands.add_parser("receive", help="receive units into a bin")
    receive.add_argument("sku")
    receive.add_argument("qty")
    receive.add_argument("--to", required=True, metavar="WAREHOUSE/BIN")
    receive.add_argument("--cost", help="the unit price paid; updates the item's average cost")
    receive.add_argument("--ref", help="a purchase order or delivery note")
    receive.add_argument("--note")
    receive.add_argument("--lot", help="the lot that arrived, for an item that tracks lots")
    receive.add_argument("--expires", metavar="DATE", help="the lot's expiry date")
    receive.set_defaults(run=run_receive)

    ship = commands.add_parser("ship", help="ship units out of a bin")
    ship.add_argument("sku")
    ship.add_argument("qty")
    ship.add_argument("--from", required=True, dest="source", metavar="WAREHOUSE/BIN")
    ship.add_argument("--ref", help="an order number")
    ship.add_argument("--note")
    ship.add_argument("--lot", help="ship this lot (default: first expiry, first out)")
    ship.set_defaults(run=run_ship)

    move = commands.add_parser("move", help="move units from one bin to another")
    move.add_argument("sku")
    move.add_argument("qty")
    move.add_argument("--from", required=True, dest="source", metavar="WAREHOUSE/BIN")
    move.add_argument("--to", required=True, metavar="WAREHOUSE/BIN")
    move.add_argument("--note")
    move.add_argument("--lot", help="move this lot (default: first expiry, first out)")
    move.set_defaults(run=run_move)

    adjust = commands.add_parser("adjust", help="set what a bin holds of an item, with a reason")
    adjust.add_argument("sku")
    adjust.add_argument("qty", help="the new level")
    adjust.add_argument("--bin", required=True, metavar="WAREHOUSE/BIN")
    adjust.add_argument("--reason", required=True)
    adjust.add_argument("--lot", help="the lot, for an item that tracks lots")
    adjust.set_defaults(run=run_adjust)

    count = commands.add_parser("count", help="record a cycle count of one item in one bin")
    count.add_argument("sku")
    count.add_argument("qty", help="what was counted")
    count.add_argument("--bin", required=True, metavar="WAREHOUSE/BIN")
    count.add_argument("--lot", help="the lot counted, for an item that tracks lots")
    count.set_defaults(run=run_count)


def _named(sku: str, lot) -> str:
    """An item, or one lot of it: "SEALANT-W lot 2403"."""
    return "%s lot %s" % (sku, lot) if lot else sku


def _picked(done: Sequence[Movement]) -> str:
    """The lots a shipment or move took, after a colon: ": lot 2403 30, lot 2405 10"."""
    if done[0].lot is None:
        return ""
    return ": " + ", ".join("lot %s %d" % (movement.lot, movement.qty) for movement in done)


def run_receive(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.receive(ctx.db(), args.sku, args.qty, args.to, unit_cost=args.cost, reference=args.ref,
                             note=args.note, costing_method=ctx.config["stock.costing"], lot=args.lot,
                             expires=args.expires)
    ctx.say("received %d %s into %s" % (done.qty, _named(done.sku, done.lot), done.target))
    return 0


def run_ship(ctx: Context, args: argparse.Namespace) -> int:
    done = lots.ship(ctx.db(), args.sku, args.qty, args.source, lot=args.lot, reference=args.ref, note=args.note,
                     allow_negative=ctx.config["stock.allow_negative"])
    ctx.say("shipped %d %s from %s%s" % (sum(movement.qty for movement in done), done[0].sku, done[0].source,
                                         _picked(done)))
    return 0


def run_move(ctx: Context, args: argparse.Namespace) -> int:
    done = lots.move(ctx.db(), args.sku, args.qty, args.source, args.to, lot=args.lot, note=args.note)
    ctx.say("moved %d %s from %s to %s%s" % (sum(movement.qty for movement in done), done[0].sku, done[0].source,
                                             done[0].target, _picked(done)))
    return 0


def run_adjust(ctx: Context, args: argparse.Namespace) -> int:
    done = inventory.adjust(ctx.db(), args.sku, args.bin, args.qty, reason=args.reason, lot=args.lot)
    if done is None:
        ctx.say("no change: %s already holds %s of %s" % (args.bin.upper(), args.qty,
                                                         _named(args.sku.upper(), args.lot and args.lot.upper())))
    else:
        sign = "+" if done.target is not None else "-"
        ctx.say("adjusted %s in %s by %s%d" % (_named(done.sku, done.lot), done.target or done.source, sign,
                                               done.qty))
    return 0


def run_count(ctx: Context, args: argparse.Namespace) -> int:
    result = inventory.count(ctx.db(), args.sku, args.bin, args.qty, lot=args.lot)
    variance = "no variance" if result.variance == 0 else "variance %+d" % result.variance
    ctx.say("counted %d %s in %s (expected %d, %s)" % (result.counted, _named(result.sku, result.lot),
                                                      result.location, result.expected, variance))
    return 0
