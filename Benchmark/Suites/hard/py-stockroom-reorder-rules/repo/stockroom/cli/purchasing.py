"""`stock po ...`: purchase orders, from a draft to the last delivery."""

from __future__ import annotations

import argparse

from ..errors import UsageError
from ..model import PO_STATUSES
from ..repo import purchase_orders as po_repo
from ..reports import output
from ..reports import purchase_orders as po_report
from ..services import purchasing
from ..util import decimals, text
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    po = commands.add_parser("po", help="purchase orders: draft, send, receive, cancel")
    actions = po.add_subparsers(dest="action", metavar="ACTION", parser_class=type(po))
    actions.required = True

    new = actions.add_parser("new", help="start a draft for a supplier")
    new.add_argument("supplier")
    new.add_argument("--expected", metavar="DATE", help="when it should arrive (default: set when it is sent)")
    new.add_argument("--note")
    new.set_defaults(run=run_new)

    suggest = actions.add_parser("suggest", help="a draft with everything of a supplier's that low-stock suggests")
    suggest.add_argument("supplier", nargs="?")
    suggest.add_argument("--all", action="store_true", help="a draft for every supplier with something to order")
    suggest.set_defaults(run=run_suggest)

    add = actions.add_parser("add", help="add a line to a draft, or change one")
    add.add_argument("number")
    add.add_argument("sku")
    add.add_argument("qty")
    add.add_argument("--price", help="unit price (default: the item's unit cost)")
    add.set_defaults(run=run_add)

    remove = actions.add_parser("remove", help="take a line off a draft")
    remove.add_argument("number")
    remove.add_argument("sku")
    remove.set_defaults(run=run_remove)

    send = actions.add_parser("send", help="mark a draft as sent to the supplier")
    send.add_argument("number")
    send.set_defaults(run=run_send)

    receive = actions.add_parser("receive", help="book a delivery against a sent order")
    receive.add_argument("number")
    receive.add_argument("--line", action="append", default=[], dest="lines", metavar="SKU=QTY",
                         help="what arrived of one item; may be repeated (default: everything outstanding)")
    receive.add_argument("--to", required=True, metavar="WAREHOUSE/BIN")
    receive.add_argument("--lot", action="append", default=[], dest="lots", metavar="SKU=LOT",
                         help="the lot that arrived of an item that tracks lots; may be repeated")
    receive.add_argument("--expires", action="append", default=[], metavar="SKU=DATE",
                         help="that lot's expiry date; may be repeated")
    receive.set_defaults(run=run_receive)

    cancel = actions.add_parser("cancel", help="cancel an order nothing of which has arrived")
    cancel.add_argument("number")
    cancel.set_defaults(run=run_cancel)

    listing = actions.add_parser("list", help="list purchase orders")
    listing.add_argument("--status", action="append", choices=PO_STATUSES, default=[], help="may be repeated")
    listing.add_argument("--open", action="store_true", help="only sent and partly received orders")
    listing.add_argument("--supplier")
    listing.add_argument("--format", choices=output.FORMATS, default="table")
    listing.set_defaults(run=run_list)

    show = actions.add_parser("show", help="one order with its lines")
    show.add_argument("number")
    show.set_defaults(run=run_show)


def run_new(ctx: Context, args: argparse.Namespace) -> int:
    order = purchasing.create(ctx.db(), args.supplier, expected_on=args.expected, note=args.note)
    ctx.say("started %s for %s" % (order.number, order.supplier))
    return 0


def run_suggest(ctx: Context, args: argparse.Namespace) -> int:
    if args.all == bool(args.supplier):
        raise UsageError("give a supplier or --all")
    if args.supplier:
        order = purchasing.from_suggestions(ctx.db(), args.supplier, ctx.config)
        ctx.say("started %s for %s with %s" % (order.number, order.supplier, text.plural(len(order.lines), "line")))
        return 0
    drafts = purchasing.from_all_suggestions(ctx.db(), ctx.config)
    for order in drafts.orders:
        ctx.say("started %s for %s with %s" % (order.number, order.supplier, text.plural(len(order.lines), "line")))
    for supplier, reason in drafts.skipped:
        ctx.say("skipped %s: %s" % (supplier, reason))
    if drafts.unsourced:
        ctx.say("no supplier to order from: %s" % ", ".join(drafts.unsourced))
    if not (drafts.orders or drafts.skipped or drafts.unsourced):
        ctx.say("nothing needs ordering")
    return 0


def run_add(ctx: Context, args: argparse.Namespace) -> int:
    order = purchasing.add_line(ctx.db(), args.number, args.sku, args.qty, unit_price=args.price)
    line = order.line(text.sku(args.sku))
    ctx.say("%s: %d %s at %s" % (order.number, line.qty, line.sku, decimals.places(line.unit_price, 4)))
    return 0


def run_remove(ctx: Context, args: argparse.Namespace) -> int:
    order = purchasing.remove_line(ctx.db(), args.number, args.sku)
    ctx.say("%s: removed %s" % (order.number, text.sku(args.sku)))
    return 0


def run_send(ctx: Context, args: argparse.Namespace) -> int:
    order = purchasing.send(ctx.db(), args.number, ctx.config)
    ctx.say("sent %s to %s (expected %s)" % (order.number, order.supplier, order.expected_on))
    return 0


def _pairs(pairs: list, shape: str) -> dict:
    """SKU=VALUE options as a mapping; ``shape`` names the form in the error for one that is not."""
    found = {}
    for pair in pairs:
        sku, sep, value = pair.partition("=")
        if not sep or not sku.strip():
            raise UsageError("%s, not %r" % (shape, pair))
        found[sku.strip()] = value.strip()
    return found


def run_receive(ctx: Context, args: argparse.Namespace) -> int:
    quantities = _pairs(args.lines, "a delivered line is SKU=QTY") if args.lines else None
    order = purchasing.receive(ctx.db(), args.number, args.to, quantities, costing_method=ctx.config["stock.costing"],
                               lots=_pairs(args.lots, "a lot is SKU=LOT"),
                               expires=_pairs(args.expires, "an expiry date is SKU=DATE"))
    outstanding = sum(line.outstanding for line in order.lines)
    if outstanding:
        ctx.say("%s is partly received: %d still outstanding" % (order.number, outstanding))
    else:
        ctx.say("%s is received in full" % order.number)
    return 0


def run_cancel(ctx: Context, args: argparse.Namespace) -> int:
    order = purchasing.cancel(ctx.db(), args.number)
    ctx.say("cancelled %s" % order.number)
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    statuses = tuple(args.status) + (("sent", "partial") if args.open else ())
    supplier = text.code(args.supplier, "supplier") if args.supplier else None
    found = po_report.rows(ctx.db(), statuses=tuple(dict.fromkeys(statuses)), supplier=supplier)
    output.write(ctx.out, args.format, po_report.FIELDS, found, ctx.decimals)
    return 0


def run_show(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    order = po_repo.get(conn, args.number.strip().upper())
    ctx.say("number:    %s" % order.number)
    ctx.say("supplier:  %s" % order.supplier)
    ctx.say("status:    %s" % order.status)
    ctx.say("created:   %s" % order.created_at[:10])
    if order.sent_at:
        ctx.say("sent:      %s" % order.sent_at[:10])
    if order.expected_on:
        ctx.say("expected:  %s" % order.expected_on)
    if order.note:
        ctx.say("note:      %s" % order.note)
    ctx.say("total:     %s %s" % (decimals.places(purchasing.total(order), ctx.decimals),
                                  ctx.config["display.currency"]))
    if order.lines:
        ctx.say("")
        output.write_table(ctx.out, po_report.LINE_FIELDS, po_report.line_rows(conn, order), ctx.decimals)
    return 0
