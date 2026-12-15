from __future__ import annotations

import os
import shutil
import tempfile
import unittest
from decimal import Decimal

from stockroom.config import loader, schema
from stockroom.errors import ConfigError


class SchemaTest(unittest.TestCase):
    def test_every_setting_has_a_default_its_type_accepts(self):
        for option in schema.SCHEMA:
            self.assertEqual(option.parse(option.show(option.default)), option.default, option.name)

    def test_integers(self):
        option = schema.option("display.decimals")
        self.assertEqual(option.parse(" 3 "), 3)
        for text, message in (("2.5", "not a whole number: '2.5'"), ("-1", "must be at least 0, not -1"),
                              ("5", "must be at most 4, not 5")):
            with self.assertRaises(ValueError) as caught:
                option.parse(text)
            self.assertEqual(str(caught.exception), message)

    def test_booleans(self):
        option = schema.option("stock.allow_negative")
        for text in ("1", "true", "Yes", "ON"):
            self.assertIs(option.parse(text), True)
        for text in ("0", "false", "no", "off"):
            self.assertIs(option.parse(text), False)
        with self.assertRaises(ValueError):
            option.parse("maybe")

    def test_lists_check_their_names(self):
        option = schema.option("report.columns")
        self.assertEqual(option.parse("sku, qty ,,value"), ("sku", "qty", "value"))
        with self.assertRaises(ValueError) as caught:
            option.parse("sku,colour,size")
        self.assertEqual(str(caught.exception), "unknown values: colour, size")
        with self.assertRaises(ValueError):
            option.parse(" , ")

    def test_text_patterns(self):
        self.assertEqual(schema.option("display.currency").parse("CHF"), "CHF")
        with self.assertRaises(ValueError):
            schema.option("display.currency").parse("chf")
        with self.assertRaises(ValueError):
            schema.option("import.delimiter").parse(";;")

    def test_choice_and_decimal(self):
        choice = schema.Choice("display", "style", "simple", ("simple", "grid"))
        self.assertEqual(choice.parse("Grid"), "grid")
        with self.assertRaises(ValueError):
            choice.parse("fancy")
        number = schema.DecimalOption("reorder", "factor", Decimal("1"), minimum=Decimal("0"))
        self.assertEqual(number.parse("1.25"), Decimal("1.25"))
        for text in ("x", "NaN", "-0.5"):
            with self.assertRaises(ValueError, msg=text):
                number.parse(text)

    def test_names_are_section_dot_key(self):
        self.assertEqual(schema.SECTIONS, ("store", "display", "report", "import", "stock", "reorder"))
        self.assertTrue(all(name == "%s.%s" % (o.section, o.key) for name, o in schema.OPTIONS.items()))


class LoaderTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="stockroom-config-")
        self.addCleanup(shutil.rmtree, self.folder, True)

    def write(self, name, text):
        path = os.path.join(self.folder, name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)
        return path

    def load(self, explicit=None, overrides=None, environ=None):
        return loader.load(explicit, overrides=overrides, environ=environ or {}, cwd=self.folder)

    def test_defaults_without_a_file(self):
        config = self.load()
        self.assertIsNone(config.path)
        self.assertEqual(config["report.limit"], 0)
        self.assertEqual(config.get("display", "currency"), "EUR")

    def test_the_file_in_the_current_folder(self):
        path = self.write("stockroom.ini", "[report]\nlimit = 10\n")
        config = self.load()
        self.assertEqual((config.path, config["report.limit"]), (path, 10))

    def test_explicit_file_wins_over_the_environment(self):
        first = self.write("a.ini", "[report]\nlimit = 1\n")
        second = self.write("b.ini", "[report]\nlimit = 2\n")
        self.write("stockroom.ini", "[report]\nlimit = 3\n")
        self.assertEqual(self.load(first, environ={"STOCKROOM_CONFIG": second})["report.limit"], 1)
        self.assertEqual(self.load(environ={"STOCKROOM_CONFIG": second})["report.limit"], 2)

    def test_overrides_win_over_the_file(self):
        path = self.write("a.ini", "[report]\nlimit = 1\nsort = qty\n")
        config = self.load(path, overrides={"report.limit": "7"})
        self.assertEqual((config["report.limit"], config["report.sort"]), (7, "qty"))

    def test_relative_store_path_is_beside_the_file(self):
        os.mkdir(os.path.join(self.folder, "site"))
        path = self.write(os.path.join("site", "stock.ini"), "[store]\npath = data/stock.db\n")
        self.assertEqual(self.load(path)["store.path"], os.path.join(self.folder, "site", "data", "stock.db"))
        self.assertEqual(self.load(overrides={"store.path": "x.db"})["store.path"], "x.db")

    def test_errors_name_the_file_and_the_setting(self):
        path = self.write("a.ini", "[import]\nmax_errors = 0\n")
        with self.assertRaises(ConfigError) as caught:
            self.load(path)
        self.assertEqual(str(caught.exception), "%s: import.max_errors: must be at least 1, not 0" % path)

    def test_unknown_section(self):
        path = self.write("a.ini", "[colours]\nbackground = red\n")
        with self.assertRaises(ConfigError) as caught:
            self.load(path)
        self.assertEqual(str(caught.exception), "%s: unknown section [colours]" % path)

    def test_not_an_ini_file(self):
        path = self.write("a.ini", "limit = 3\n")
        with self.assertRaises(ConfigError):
            self.load(path)

    def test_sort_must_be_a_report_field(self):
        path = self.write("a.ini", "[report]\nsort = colour\n")
        with self.assertRaises(ConfigError) as caught:
            self.load(path)
        self.assertEqual(str(caught.exception), "%s: report.sort: unknown field: colour" % path)

    def test_assignments(self):
        self.assertEqual(loader.parse_assignments(["report.limit=5", "display.currency = USD"]),
                         {"report.limit": "5", "display.currency": " USD"})
        with self.assertRaises(ConfigError):
            loader.parse_assignments(["limit=5"])

    def test_items_follow_the_schema(self):
        names = [name for name, _ in self.load().items()]
        self.assertEqual(names, [option.name for option in schema.SCHEMA])

    def test_replace(self):
        config = self.load().replace(report__limit=4)
        self.assertEqual(config["report.limit"], 4)
        with self.assertRaises(KeyError):
            self.load().replace(report__colour="red")
