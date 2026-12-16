"""`stock db migrate`: the schema migration, run on its own and reported."""

from __future__ import annotations

import argparse

from .. import db
from ..db import migrations
from ..util import text
from .context import Context


def register(commands: argparse._SubParsersAction) -> None:
    parser = commands.add_parser("db", help="the database itself: migrate it")
    actions = parser.add_subparsers(dest="action", metavar="ACTION", parser_class=type(parser))
    actions.required = True
    migrate = actions.add_parser("migrate", help="bring the database up to the latest schema")
    migrate.add_argument("--dry-run", action="store_true", help="say what would change, change nothing")
    migrate.set_defaults(run=run_migrate)


def run_migrate(ctx: Context, args: argparse.Namespace) -> int:
    conn = db.connect(ctx.db_path, timeout=ctx.config["store.timeout"], upgrade=False)
    try:
        outcome = migrations.migrate(conn, dry_run=args.dry_run)
    except migrations.Blocked as blocked:
        for problem in blocked.problems:
            ctx.warn(problem)
        ctx.warn("nothing changed: %s cannot be migrated" % text.plural(len(blocked.problems), "bin"))
        return 2
    finally:
        conn.close()
    if outcome.before == outcome.after:
        ctx.say("%s is up to date (schema %d)" % (ctx.db_path, outcome.after))
        return 0
    prefix = "would " if args.dry_run else ""
    ctx.say("%s%s %s from schema %d to %d" % (prefix, "migrate" if args.dry_run else "migrated", ctx.db_path,
                                             outcome.before, outcome.after))
    for warehouse, old, new in outcome.renamed:
        ctx.say("%s%s bin %s/%s to %s/%s" % (prefix, "rename" if args.dry_run else "renamed", warehouse, old,
                                             warehouse, new))
    return 0
