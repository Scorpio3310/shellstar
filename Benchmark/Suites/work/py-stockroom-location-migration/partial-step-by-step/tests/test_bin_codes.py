from __future__ import annotations

import os
import shutil
import sqlite3
import tempfile
import unittest

from stockroom import db
from stockroom.db import migrations
from stockroom.errors import ValidationError
from stockroom.util import bincodes
from tests.helpers import StockroomTest


class BinCodeTest(unittest.TestCase):
    def test_codes_are_read_however_they_are_written(self):
        for written in ("A-03-2", "a-03-2", "A 03 2", "A03/2", "a3-2", " A - 3 / 2 "):
            self.assertEqual(bincodes.read(written), ("A-03-2", "A", 3, 2), written)
        self.assertEqual(bincodes.read("bc12"), ("BC-12", "BC", 12, None))
        self.assertEqual(bincodes.read("transit"), ("TRANSIT", None, None, None))

    def test_other_codes_are_not_bin_codes(self):
        for written in ("17", "A-0", "A-03-0", "A-03-12", "ABC-1", "A-03-2-1", "A_03", "A--03"):
            self.assertIsNone(bincodes.read(written), written)
            with self.assertRaises(ValidationError):
                bincodes.standard(written)


class BinListTest(StockroomTest):
    seeded = False

    def test_bins_are_listed_in_walking_order(self):
        self.stock("warehouse", "add", "MAIN", "--name", "Main")
        for place in ("MAIN/B-01", "MAIN/A-12", "MAIN/A-100", "MAIN/A-03-1", "MAIN/A-03", "MAIN/DOCK", "MAIN/A-2"):
            self.assertEqual(self.stock("bin", "add", place).code, 0)
        listed = [line.split()[0] for line in self.stock("bin", "list").out.splitlines()[2:]]
        self.assertEqual(listed, ["MAIN/A-02", "MAIN/A-03", "MAIN/A-03-1", "MAIN/A-12", "MAIN/A-100", "MAIN/B-01",
                                  "MAIN/DOCK"])


class MigrationTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="stockroom-db-")
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.path = os.path.join(self.folder, "stock.db")

    def old(self, *codes):
        conn = sqlite3.connect(self.path, isolation_level=None)
        conn.executescript("BEGIN;" + "".join(migrations.STEPS[:5]) +
                           "INSERT INTO meta VALUES ('schema_version', '5');"
                           "INSERT INTO warehouses VALUES ('MAIN', 'Main');"
                           "INSERT INTO items (sku, name, category, created_at) VALUES ('NUT', 'Nut', 'misc', 'x');"
                           "COMMIT;")
        for code in codes:
            conn.execute("INSERT INTO bins (warehouse, code) VALUES ('MAIN', ?)", (code,))
        conn.execute("INSERT INTO stock VALUES ('NUT', 'MAIN', ?, 5)", (codes[0],))
        conn.execute("INSERT INTO movements (at, kind, sku, qty, to_warehouse, to_bin) VALUES ('x', 'receive', 'NUT',"
                     " 5, 'MAIN', ?)", (codes[0],))
        conn.close()

    def test_codes_are_rewritten_everywhere(self):
        self.old("a3-2", "TRANSIT")
        conn = db.connect(self.path)
        self.addCleanup(conn.close)
        self.assertEqual(db.version(conn), 6)
        self.assertEqual([tuple(row) for row in conn.execute("SELECT code, aisle, rack, level FROM bins ORDER BY code")],
                         [("A-03-2", "A", 3, 2), ("TRANSIT", None, None, None)])
        self.assertEqual(conn.execute("SELECT bin FROM stock").fetchone()[0], "A-03-2")
        self.assertEqual(conn.execute("SELECT to_bin FROM movements").fetchone()[0], "A-03-2")

    def test_a_database_with_a_bad_code_is_left_as_it_was(self):
        self.old("a3-2", "A-03-2-1")
        with self.assertRaises(migrations.MigrationRefused) as caught:
            conn = sqlite3.connect(self.path, isolation_level=None)
            try:
                migrations.migrate(conn)
            finally:
                conn.close()
        self.assertEqual(caught.exception.problems, ["MAIN/A-03-2-1: not a bin code"])
        conn = sqlite3.connect(self.path)
        self.addCleanup(conn.close)
        self.assertEqual(conn.execute("SELECT code FROM bins ORDER BY code").fetchall(), [("A-03-2-1",), ("a3-2",)])
        self.assertEqual(conn.execute("SELECT value FROM meta").fetchone()[0], "5")
