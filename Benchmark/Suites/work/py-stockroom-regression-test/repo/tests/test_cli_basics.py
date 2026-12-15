from __future__ import annotations

import contextlib
import io
import os
import subprocess
import sys

from stockroom import __version__
from stockroom.cli import main
from tests.helpers import StockroomTest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def run(argv, environ=None):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = main(argv, environ={} if environ is None else environ)
    return code, out.getvalue(), err.getvalue()


class CommandLineTest(StockroomTest):
    seeded = False

    def test_init_makes_a_database(self):
        path = os.path.join(self.folder, "new.db")
        code, out, _ = run(["--db", path, "init"])
        self.assertEqual((code, out), (0, "database %s is ready (schema 5)\n" % path))
        self.assertTrue(os.path.exists(path))

    def test_other_commands_need_one(self):
        path = os.path.join(self.folder, "missing.db")
        code, out, err = run(["--db", path, "item", "list"])
        self.assertEqual((code, out), (2, ""))
        self.assertEqual(err, "stock: no database at %s (run `stock init` to make one)\n" % path)
        self.assertFalse(os.path.exists(path))

    def test_database_from_the_environment(self):
        code, out, _ = run(["warehouse", "add", "MAIN", "--name", "Main"], environ={"STOCKROOM_DB": self.db_path})
        self.assertEqual(code, 0)
        self.assertEqual(self.stock("warehouse", "add", "MAIN", "--name", "Main").code, 2)

    def test_database_from_the_config(self):
        self.write("site.ini", "[store]\npath = stock.db\n")
        code, _, err = run(["--config", os.path.join(self.folder, "site.ini"), "warehouse", "add", "MAIN", "--name",
                            "Main"])
        self.assertEqual(code, 0, err)
        self.assertEqual(self.stock("warehouse", "add", "MAIN", "--name", "Main").code, 2)

    def test_no_command(self):
        code, _, err = run([])
        self.assertEqual(code, 2)
        self.assertIn("required", err)

    def test_unknown_command(self):
        code, _, err = run(["restock"])
        self.assertEqual(code, 2)
        self.assertTrue(err.startswith("stock: argument COMMAND: invalid choice: 'restock'"), err)

    def test_version(self):
        code, out, _ = run(["--version"])
        self.assertEqual((code, out), (0, "stock %s\n" % __version__))

    def test_bad_set(self):
        code, _, err = run(["--set", "report.limit", "config", "check"])
        self.assertEqual((code, err), (2, "stock: --set takes section.key=value, not 'report.limit'\n"))
        code, _, err = run(["--set", "report.colour=red", "config", "check"])
        self.assertEqual((code, err), (2, "stock: --set: unknown setting report.colour\n"))
        code, _, err = run(["--set", "display.decimals=9", "config", "check"])
        self.assertEqual((code, err), (2, "stock: command line: display.decimals: must be at most 4, not 9\n"))

    def test_as_a_module(self):
        environment = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        done = subprocess.run([sys.executable, "-m", "stockroom", "--db", self.db_path, "receive", "X-1", "1", "--to",
                               "MAIN/A-01"], cwd=ROOT, env=environment, capture_output=True, text=True, timeout=30)
        self.assertEqual((done.returncode, done.stdout, done.stderr), (2, "", "stock: no such item: X-1\n"))
