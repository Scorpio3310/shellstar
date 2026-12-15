from __future__ import annotations

import os

from tests.helpers import StockroomTest


class ConfigCommandTest(StockroomTest):
    seeded = False

    def test_show_defaults(self):
        result = self.stock("config", "show")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "setting                    value\n"
                         "-------------------------  -------------------------------------\n"
                         "store.path                 stockroom.db\n"
                         "store.timeout              5\n"
                         "display.decimals           2\n"
                         "display.currency           EUR\n"
                         "display.date_format        %Y-%m-%d\n"
                         "report.columns             sku,name,warehouse,bin,qty,unit,value\n"
                         "report.sort                sku\n"
                         "report.limit               0\n"
                         "import.delimiter           ,\n"
                         "import.encoding            utf-8\n"
                         "import.max_errors          20\n"
                         "stock.allow_negative       false\n"
                         "stock.costing              average\n"
                         "reorder.default_lead_days  7\n"
                         "reorder.safety_days        2\n"
                         "reorder.pack_size          1\n"
                         "reorder.min_order_value    0\n")

    def test_show_one_section_from_a_file(self):
        path = self.write("site.ini", "[report]\nlimit = 25\nsort = value\n\n[display]\ncurrency = GBP\n")
        result = self.stock("--config", path, "config", "show", "--section", "report")
        self.assertEqual(result.out,
                         "setting         value\n"
                         "--------------  -------------------------------------\n"
                         "report.columns  sku,name,warehouse,bin,qty,unit,value\n"
                         "report.sort     value\n"
                         "report.limit    25\n")

    def test_the_command_line_wins(self):
        path = self.write("site.ini", "[report]\nlimit = 25\n")
        result = self.stock("--config", path, "--set", "report.limit=3", "config", "show", "--section", "report")
        self.assertIn("report.limit    3", result.out.splitlines())

    def test_check(self):
        path = self.write("site.ini", "[stock]\nallow_negative = yes\n")
        result = self.stock("--config", path, "config", "check")
        self.assertEqual(result.out, "settings OK (%s)\n" % path)
        self.assertEqual(self.stock("config", "check").out, "settings OK (no config file; the defaults)\n")

    def test_config_from_the_environment(self):
        path = self.write("other.ini", "[display]\ndecimals = 3\n")
        result = self.stock("config", "show", "--section", "display", environ={"STOCKROOM_CONFIG": path})
        self.assertIn("display.decimals     3", result.out.splitlines())

    def test_bad_value(self):
        path = self.write("site.ini", "[report]\nlimit = ten\n")
        result = self.stock("--config", path, "config", "check")
        self.assertEqual((result.code, result.out), (2, ""))
        self.assertEqual(result.err, "stock: %s: report.limit: not a whole number: 'ten'\n" % path)

    def test_unknown_setting(self):
        path = self.write("site.ini", "[report]\ncolums = sku\n")
        result = self.stock("--config", path, "config", "check")
        self.assertEqual(result.err, "stock: %s: unknown setting colums in [report]\n" % path)

    def test_missing_file(self):
        result = self.stock("--config", os.path.join(self.folder, "nope.ini"), "config", "check")
        self.assertEqual(result.code, 2)
        self.assertIn("--config names a config file that does not exist", result.err)
