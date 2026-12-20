"""Shared test setup: a fresh database in a temporary folder, a frozen clock, a standard stockroom, and a way to
run the `stock` command in process."""

from __future__ import annotations

import contextlib
import io
import os
import shutil
import tempfile
import unittest
from datetime import datetime, timezone
from typing import NamedTuple

from stockroom import db
from stockroom.cli import main
from stockroom.config import loader
from stockroom.services import catalog, inventory
from stockroom.util import clock

FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
NOON = datetime(2026, 3, 14, 12, 0, tzinfo=timezone.utc)


class Result(NamedTuple):
    code: int
    out: str
    err: str


def fixture(name: str) -> str:
    return os.path.join(FIXTURES, name)


def seed(conn) -> None:
    """The standard stockroom: two suppliers, two warehouses with five bins, seven items, some stock."""
    catalog.add_supplier(conn, "ACME", "Acme Fasteners", email="orders@acme.example", lead_days=5)
    catalog.add_supplier(conn, "NORD", "Nordic Electrical")
    catalog.add_warehouse(conn, "MAIN", "Main warehouse")
    catalog.add_warehouse(conn, "EAST", "East depot")
    for location in ("MAIN/A-01", "MAIN/A-02", "MAIN/B-01", "EAST/R-01", "EAST/R-02"):
        catalog.add_bin(conn, location)
    catalog.add_item(conn, "BOLT-M8", "Hex bolt M8 x 40, zinc plated", "fasteners", supplier="ACME",
                     unit_cost="0.12", reorder_point=200, reorder_qty=1000)
    catalog.add_item(conn, "NUT-M8", "Hex nut M8", "fasteners", supplier="ACME", unit_cost="0.04",
                     reorder_point=200, reorder_qty=1000)
    catalog.add_item(conn, "WASHER-M8", "Washer M8", "fasteners", supplier="ACME", unit_cost="0.02")
    catalog.add_item(conn, "CABLE-3G15", "Installation cable 3G1.5 mm2, grey PVC sheath", "cable", unit="m",
                     supplier="NORD", unit_cost="0.85", reorder_point=100, reorder_qty=500)
    catalog.add_item(conn, "TAPE-PVC", "PVC insulating tape 19mm blue", "consumables", unit="roll",
                     supplier="NORD", unit_cost="1.10", reorder_point=20, reorder_qty=40)
    catalog.add_item(conn, "GLOVE-L", "Work gloves, nitrile coated, size L", "safety", unit="pair", supplier="ACME",
                     unit_cost="2.35", reorder_point=10, reorder_qty=50)
    catalog.add_item(conn, "HELMET", "Safety helmet EN 397 white", "safety", supplier="NORD", unit_cost="12.40")
    receipts = [
        ("BOLT-M8", 500, "MAIN/A-01"), ("BOLT-M8", 120, "EAST/R-01"), ("NUT-M8", 150, "MAIN/A-01"),
        ("WASHER-M8", 900, "MAIN/A-02"), ("CABLE-3G15", 250, "MAIN/B-01"), ("CABLE-3G15", 80, "EAST/R-02"),
        ("TAPE-PVC", 18, "MAIN/A-02"), ("GLOVE-L", 40, "EAST/R-01"), ("HELMET", 6, "MAIN/B-01"),
    ]
    for sku, qty, location in receipts:
        inventory.receive(conn, sku, qty, location)


class StockroomTest(unittest.TestCase):
    """A test with its own database (``self.conn``, at ``self.db_path``) and the clock frozen at ``NOON``."""

    seeded = True

    def setUp(self) -> None:
        self.folder = tempfile.mkdtemp(prefix="stockroom-test-")
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.db_path = os.path.join(self.folder, "stock.db")
        frozen = clock.frozen(NOON)
        frozen.__enter__()
        self.addCleanup(frozen.__exit__, None, None, None)
        self.conn = db.connect(self.db_path, create=True)
        self.addCleanup(self.conn.close)
        if self.seeded:
            seed(self.conn)

    def stock(self, *argv: str, environ: dict | None = None, db: str | None = None) -> Result:
        """Runs `stock --db <this test's database> ARGV` and returns its exit status and output. ``db`` names
        another database."""
        out, err = io.StringIO(), io.StringIO()
        environment = {} if environ is None else dict(environ)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = main(["--db", db or self.db_path] + list(argv), environ=environment)
        return Result(code, out.getvalue(), err.getvalue())

    def write(self, name: str, content: str) -> str:
        """Writes a file in the test's folder and returns its path."""
        path = os.path.join(self.folder, name)
        with open(path, "w", encoding="utf-8", newline="") as handle:
            handle.write(content)
        return path

    def config(self, **values: str):
        """The default settings with some changed: config(**{"report.limit": "5"})."""
        return loader.load(None, overrides=values, environ={}, cwd=self.folder)
