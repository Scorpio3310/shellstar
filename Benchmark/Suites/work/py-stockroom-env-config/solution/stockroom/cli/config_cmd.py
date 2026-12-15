"""`stock config show` and `stock config check`: what the settings are, where they come from, and whether they are
valid."""

from __future__ import annotations

import argparse

import tabletext

from ..config import schema
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    config = commands.add_parser("config", help="show or check the settings")
    actions = config.add_subparsers(dest="action", metavar="ACTION", parser_class=type(config))
    actions.required = True
    show = actions.add_parser("show", help="every setting and its value")
    show.add_argument("--section", choices=schema.SECTIONS, help="only one section")
    show.add_argument("--sources", action="store_true",
                      help="say where each value comes from: default, file, env or --set")
    show.set_defaults(run=run_show)
    check = actions.add_parser("check", help="read the settings and say whether they are valid")
    check.set_defaults(run=run_check)


def run_show(ctx: Context, args: argparse.Namespace) -> int:
    table = tabletext.Table(["setting", "value", "source"] if args.sources else ["setting", "value"])
    for name, value in ctx.config.items():
        if args.section and not name.startswith(args.section + "."):
            continue
        row = [name, schema.option(name).show(value)]
        table.add_row(row + [ctx.config.source(name)] if args.sources else row)
    print(tabletext.render(table), file=ctx.out)
    return 0


def run_check(ctx: Context, args: argparse.Namespace) -> int:
    # Loading the settings already checked them: a bad value never gets this far.
    where = ctx.config.path or "no config file; the defaults"
    ctx.say("settings OK (%s)" % where)
    return 0
