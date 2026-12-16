"""`stock transfer ...`: sending stock from one warehouse to another. (CSV import and export are in transfer.py.)"""

from __future__ import annotations

import argparse

from ..model import TRANSFER_STATUSES
from ..repo import transfers as transfer_repo
from ..reports import output
from ..reports import transfers as transfer_report
from ..services import transfers
from ..util import text
from .context import Context
from .purchasing import _pairs
from .reports import _format_option, _warehouse


def register(commands: argparse._SubParsersAction) -> None:
    transfer = commands.add_parser("transfer", help="send stock to another warehouse: draft, send, receive")
    actions = transfer.add_subparsers(dest="action", metavar="ACTION", parser_class=type(transfer))
    actions.required = True

    new = actions.add_parser("new", help="start a draft from one warehouse to another")
    new.add_argument("source", metavar="FROM")
    new.add_argument("target", metavar="TO")
    new.add_argument("--note")
    new.set_defaults(run=run_new)

    add = actions.add_parser("add", help="add a line to a draft, or change one")
    add.add_argument("number")
    add.add_argument("sku")
    add.add_argument("qty")
    add.add_argument("--from", required=True, dest="bin", metavar="BIN", help="the bin it is taken from")
    add.set_defaults(run=run_add)

    remove = actions.add_parser("remove", help="take a line off a draft")
    remove.add_argument("number")
    remove.add_argument("sku")
    remove.set_defaults(run=run_remove)

    send = actions.add_parser("send", help="send a draft: its stock goes into transit")
    send.add_argument("number")
    send.set_defaults(run=run_send)

    receive = actions.add_parser("receive", help="receive what arrived into a bin of the receiving warehouse")
    receive.add_argument("number")
    receive.add_argument("--to", required=True, metavar="BIN")
    receive.add_argument("--line", action="append", default=[], dest="lines", metavar="SKU=QTY",
                         help="what arrived of one item; may be repeated (default: everything outstanding)")
    receive.set_defaults(run=run_receive)

    cancel = actions.add_parser("cancel", help="cancel a draft, or a transfer in transit")
    cancel.add_argument("number")
    cancel.set_defaults(run=run_cancel)

    listing = actions.add_parser("list", help="list transfers")
    listing.add_argument("--status", action="append", choices=TRANSFER_STATUSES, default=[],
                         help="may be repeated")
    listing.add_argument("--open", action="store_true", help="only transfers in transit")
    listing.add_argument("--warehouse", help="only transfers from or to this warehouse")
    _format_option(listing)
    listing.set_defaults(run=run_list)

    show = actions.add_parser("show", help="one transfer with its lines")
    show.add_argument("number")
    show.set_defaults(run=run_show)


def run_new(ctx: Context, args: argparse.Namespace) -> int:
    transfer = transfers.create(ctx.db(), args.source, args.target, note=args.note)
    ctx.say("started %s from %s to %s" % (transfer.number, transfer.source, transfer.target))
    return 0


def run_add(ctx: Context, args: argparse.Namespace) -> int:
    transfer = transfers.add_line(ctx.db(), args.number, args.sku, args.qty, args.bin)
    line = transfer.line(text.sku(args.sku))
    ctx.say("%s: %d %s from %s/%s" % (transfer.number, line.qty, line.sku, transfer.source, line.bin))
    return 0


def run_remove(ctx: Context, args: argparse.Namespace) -> int:
    transfer = transfers.remove_line(ctx.db(), args.number, args.sku)
    ctx.say("%s: removed %s" % (transfer.number, text.sku(args.sku)))
    return 0


def run_send(ctx: Context, args: argparse.Namespace) -> int:
    transfer = transfers.send(ctx.db(), args.number)
    ctx.say("sent %s: %s in transit to %s" % (transfer.number,
                                              text.plural(sum(line.qty for line in transfer.lines), "unit"),
                                              transfer.target))
    return 0


def run_receive(ctx: Context, args: argparse.Namespace) -> int:
    quantities = _pairs(args.lines, "a received line is SKU=QTY") if args.lines else None
    transfer = transfers.receive(ctx.db(), args.number, args.to, quantities)
    outstanding = sum(line.outstanding for line in transfer.lines)
    if outstanding:
        ctx.say("%s is partly received: %d still in transit" % (transfer.number, outstanding))
    else:
        ctx.say("%s is received in full" % transfer.number)
    return 0


def run_cancel(ctx: Context, args: argparse.Namespace) -> int:
    transfer = transfers.cancel(ctx.db(), args.number)
    ctx.say("cancelled %s" % transfer.number)
    return 0


def run_list(ctx: Context, args: argparse.Namespace) -> int:
    statuses = tuple(args.status) + (("sent", "partial") if args.open else ())
    found = transfer_report.rows(ctx.db(), statuses=tuple(dict.fromkeys(statuses)),
                                 warehouse=_warehouse(ctx, args.warehouse))
    output.write(ctx.out, args.format, transfer_report.FIELDS, found, ctx.decimals)
    return 0


def run_show(ctx: Context, args: argparse.Namespace) -> int:
    conn = ctx.db()
    transfer = transfer_repo.get(conn, args.number.strip().upper())
    ctx.say("number:    %s" % transfer.number)
    ctx.say("from:      %s" % transfer.source)
    ctx.say("to:        %s" % transfer.target)
    ctx.say("status:    %s" % transfer.status)
    ctx.say("created:   %s" % transfer.created_at[:10])
    if transfer.sent_at:
        ctx.say("sent:      %s" % transfer.sent_at[:10])
    if transfer.received_at:
        ctx.say("received:  %s" % transfer.received_at[:10])
    if transfer.note:
        ctx.say("note:      %s" % transfer.note)
    if transfer.lines:
        ctx.say("")
        output.write_table(ctx.out, transfer_report.LINE_FIELDS, transfer_report.line_rows(conn, transfer),
                           ctx.decimals)
    return 0
