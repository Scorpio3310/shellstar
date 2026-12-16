"""`stock db migrate`: bring a database up to the latest schema, or say what that would do."""

from __future__ import annotations

import argparse

from .. import db
from ..db import migrations
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    database = commands.add_parser("db", help="look after the database")
    actions = database.add_subparsers(dest="action", metavar="ACTION", parser_class=type(database))
    actions.required = True
    migrate = actions.add_parser("migrate", help="bring the database up to the latest schema, in one transaction")
    migrate.add_argument("--dry-run", action="store_true", help="say what would change, and change nothing")
    migrate.set_defaults(run=run_migrate)


def run_migrate(ctx: Context, args: argparse.Namespace) -> int:
    conn = db.connect(ctx.db_path, timeout=ctx.config["store.timeout"], migrate=False)
    try:
        done = migrations.plan(conn) if args.dry_run else migrations.migrate(conn)
    finally:
        conn.close()
    if not done.needed:
        ctx.say("%s is up to date (schema %d)" % (ctx.db_path, done.end))
        return 0
    would = "would " if args.dry_run else ""
    ctx.say("%s %s from schema %d to %d" % ("would migrate" if args.dry_run else "migrated", ctx.db_path, done.start,
                                            done.end))
    for warehouse, old, new in done.renames:
        ctx.say("%s bin %s/%s to %s/%s" % (would + "rename" if args.dry_run else "renamed", warehouse, old, warehouse,
                                           new))
    return 0
