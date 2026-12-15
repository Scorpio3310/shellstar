from __future__ import annotations

import os
import shutil
import sqlite3
import tempfile
import unittest

from stockroom import db
from stockroom.db import migrations
from stockroom.errors import DatabaseError


class DatabaseTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="stockroom-db-")
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.path = os.path.join(self.folder, "stock.db")

    def test_create_migrates_to_the_latest_schema(self):
        conn = db.connect(self.path, create=True)
        self.addCleanup(conn.close)
        self.assertEqual(db.version(conn), migrations.LATEST)
        columns = [row[1] for row in conn.execute("PRAGMA table_info(items)")]
        self.assertIn("supplier", columns)
        self.assertIn("active", columns)

    def test_missing_database(self):
        with self.assertRaises(DatabaseError):
            db.connect(self.path)
        self.assertFalse(os.path.exists(self.path))

    def test_old_database_is_brought_up_to_date(self):
        conn = sqlite3.connect(self.path, isolation_level=None)
        conn.executescript("BEGIN;" + migrations.STEPS[0] +
                           "INSERT INTO meta VALUES ('schema_version', '1');"
                           "INSERT INTO items (sku, name, category, created_at) VALUES ('A-1', 'A', 'misc', 'x');"
                           "COMMIT;")
        conn.close()
        conn = db.connect(self.path)
        self.addCleanup(conn.close)
        self.assertEqual(db.version(conn), migrations.LATEST)
        self.assertEqual(tuple(conn.execute("SELECT sku, active, supplier FROM items").fetchone()), ("A-1", 1, None))

    def test_newer_database_is_refused(self):
        conn = db.connect(self.path, create=True)
        conn.execute("UPDATE meta SET value = '99' WHERE key = 'schema_version'")
        conn.close()
        with self.assertRaises(DatabaseError) as caught:
            db.connect(self.path)
        self.assertIn("newer stockroom", str(caught.exception))

    def test_other_databases_are_refused(self):
        conn = sqlite3.connect(self.path)
        conn.execute("CREATE TABLE notes (text TEXT)")
        conn.commit()
        conn.close()
        with self.assertRaises(DatabaseError):
            db.connect(self.path)

    def test_a_file_that_is_not_a_database(self):
        with open(self.path, "w") as handle:
            handle.write("not sqlite\n" * 100)
        with self.assertRaises(DatabaseError):
            db.connect(self.path)

    def test_transaction_rolls_back(self):
        conn = db.connect(db.MEMORY)
        self.addCleanup(conn.close)
        with self.assertRaises(RuntimeError):
            with db.transaction(conn):
                conn.execute("INSERT INTO warehouses VALUES ('MAIN', 'Main')")
                raise RuntimeError("stop")
        self.assertEqual(conn.execute("SELECT count(*) FROM warehouses").fetchone()[0], 0)

    def test_nested_transactions_join(self):
        conn = db.connect(db.MEMORY)
        self.addCleanup(conn.close)
        with self.assertRaises(RuntimeError):
            with db.transaction(conn):
                with db.transaction(conn):
                    conn.execute("INSERT INTO warehouses VALUES ('MAIN', 'Main')")
                raise RuntimeError("stop")
        self.assertEqual(conn.execute("SELECT count(*) FROM warehouses").fetchone()[0], 0)

    def test_foreign_keys_hold(self):
        conn = db.connect(db.MEMORY)
        self.addCleanup(conn.close)
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute("INSERT INTO bins (warehouse, code) VALUES ('NOPE', 'A-1')")
