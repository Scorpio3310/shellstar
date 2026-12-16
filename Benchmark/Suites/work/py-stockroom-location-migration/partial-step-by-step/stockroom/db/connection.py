"""Opening the database. Every command opens it once, works in transactions, and closes it."""

from __future__ import annotations

import contextlib
import os
import sqlite3
from typing import Iterator

from ..errors import DatabaseError
from ..util import text
from . import migrations

MEMORY = ":memory:"


def connect(path: str, *, create: bool = False, timeout: int = 5, migrate: bool = True) -> sqlite3.Connection:
    """A connection to the database at ``path``, migrated to the latest schema (as it is, with ``migrate`` false:
    for ``stock db migrate``, which says what it does).

    A database that does not exist is made only when ``create`` is true (``stock init``); otherwise it is an
    error that says how to make one. A database whose bins stop the migration is left as it is, with an error
    that says how to see why.
    """
    if path != MEMORY:
        if not os.path.exists(path):
            if not create:
                raise DatabaseError("no database at %s (run `stock init` to make one)" % path)
            folder = os.path.dirname(os.path.abspath(path))
            if not os.path.isdir(folder):
                raise DatabaseError("cannot make a database in %s: no such folder" % folder)
        elif os.path.isdir(path):
            raise DatabaseError("%s is a folder, not a database" % path)
    try:
        conn = sqlite3.connect(path, timeout=timeout, isolation_level=None)
    except sqlite3.Error as error:
        raise DatabaseError("cannot open %s: %s" % (path, error))
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    if not migrate:
        return conn
    try:
        migrations.migrate(conn)
    except migrations.MigrationRefused as refused:
        conn.close()
        raise DatabaseError("%s needs migrating, but %s cannot be migrated: run `stock db migrate --dry-run` to see "
                            "why" % (path, text.plural(len(refused.problems), "bin")))
    except sqlite3.DatabaseError as error:
        conn.close()
        raise DatabaseError("cannot use %s: %s" % (path, error))
    except DatabaseError:
        conn.close()
        raise
    return conn


@contextlib.contextmanager
def transaction(conn: sqlite3.Connection) -> Iterator[sqlite3.Connection]:
    """A block that is written as a whole or not at all. Nested blocks join the outer one."""
    if conn.in_transaction:
        yield conn
        return
    conn.execute("BEGIN IMMEDIATE")
    try:
        yield conn
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    else:
        conn.execute("COMMIT")
