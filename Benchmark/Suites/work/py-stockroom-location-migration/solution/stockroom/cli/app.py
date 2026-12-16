"""The `stock` command: global options, the subcommands, and how errors become exit statuses.

Exit statuses: 0 when the command did what it was asked; 1 when `stock check` found problems; 2 for a usage
error, a value that breaks a rule, or a missing record (with one line on standard error saying why). Anything
else is a bug and shows a traceback.
"""

from __future__ import annotations

import argparse
import sys
from typing import Optional, Sequence

from .. import __version__
from ..config import loader
from ..errors import ImportFailed, StockError
from ..db.migrations import MigrationRefused
from . import (config_cmd, database, history, items, labels, locations, lots, maintenance, prices, purchasing, reports,
               stock, transfer, transfers)
from .context import Context

MODULES = (items, locations, stock, lots, transfers, purchasing, prices, reports, history, transfer, maintenance,
           labels, config_cmd, database)


class Parser(argparse.ArgumentParser):
    """argparse, with errors in the same form as stockroom's own: one line, exit status 2."""

    def error(self, message: str) -> None:  # type: ignore[override]
        self.exit(2, "stock: %s\n(see `%s --help`)\n" % (message, self.prog))


def build_parser() -> argparse.ArgumentParser:
    parser = Parser(prog="stock", description="Inventory for a small warehouse: items, bins, movements, reports.")
    parser.add_argument("--version", action="version", version="stock %s" % __version__)
    parser.add_argument("--db", metavar="PATH", help="the database (default: the config's store.path)")
    parser.add_argument("--config", metavar="PATH", help="the config file (default: ./stockroom.ini)")
    parser.add_argument("--set", metavar="SECTION.KEY=VALUE", action="append", default=[], dest="settings",
                        help="override a setting for this run; may be repeated")
    commands = parser.add_subparsers(dest="command", metavar="COMMAND", parser_class=Parser)
    commands.required = True
    init = commands.add_parser("init", help="make a new database, or bring one up to date")
    init.set_defaults(run=run_init)
    for module in MODULES:
        module.register(commands)
    return parser


def run_init(ctx: Context, args: argparse.Namespace) -> int:
    from .. import db

    conn = ctx.db(create=True)
    ctx.say("database %s is ready (schema %d)" % (ctx.db_path, db.version(conn)))
    return 0


def main(argv: Optional[Sequence[str]] = None, *, environ=None) -> int:
    """Runs the command line ``argv`` (default: sys.argv[1:]) and returns the exit status."""
    argv = list(sys.argv[1:] if argv is None else argv)
    parser = build_parser()
    try:
        args = parser.parse_args(argv)
    except SystemExit as stop:
        return stop.code if isinstance(stop.code, int) else 2
    ctx: Optional[Context] = None
    try:
        overrides = loader.parse_assignments(args.settings)
        config = loader.load(args.config, overrides=overrides, environ=environ)
        ctx = Context(config, db_path=args.db, environ=environ)
        return args.run(ctx, args)
    except (ImportFailed, MigrationRefused) as failed:
        for line in failed.lines():
            print("stock: %s" % line, file=sys.stderr)
        return failed.exit_code
    except StockError as error:
        print("stock: %s" % error, file=sys.stderr)
        return error.exit_code
    except BrokenPipeError:
        return 1
    finally:
        if ctx is not None:
            ctx.close()
