from __future__ import annotations

import json

from tests.helpers import StockroomTest

DEFAULT = (
    "sku         name                              warehouse  bin   qty  unit   value\n"
    "----------  --------------------------------  ---------  ----  ---  ----  ------\n"
    "BOLT-M8     Hex bolt M8 x 40, zinc plated     EAST       R-01  120  ea     14.40\n"
    "BOLT-M8     Hex bolt M8 x 40, zinc plated     MAIN       A-01  500  ea     60.00\n"
    "CABLE-3G15  Installation cable 3G1.5 mm2,...  EAST       R-02   80  m      68.00\n"
    "CABLE-3G15  Installation cable 3G1.5 mm2,...  MAIN       B-01  250  m     212.50\n"
    "GLOVE-L     Work gloves, nitrile coated, ...  EAST       R-01   40  pair   94.00\n"
    "HELMET      Safety helmet EN 397 white        MAIN       B-01    6  ea     74.40\n"
    "NUT-M8      Hex nut M8                        MAIN       A-01  150  ea      6.00\n"
    "TAPE-PVC    PVC insulating tape 19mm blue     MAIN       A-02   18  roll   19.80\n"
    "WASHER-M8   Washer M8                         MAIN       A-02  900  ea     18.00\n"
)


def body(out):
    """The table's lines under its header and rule."""
    return out.splitlines()[2:]


def first_words(out):
    return [line.split()[0] for line in body(out)]


class ReportTableTest(StockroomTest):
    def test_default_report(self):
        result = self.stock("report")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out, DEFAULT)

    def test_long_names_are_clipped(self):
        lines = body(self.stock("report", "--columns", "sku,name").out)
        self.assertIn("CABLE-3G15  Installation cable 3G1.5 mm2,...", lines)
        self.assertTrue(all(len(line) <= 12 + 32 for line in lines))

    def test_chosen_columns(self):
        result = self.stock("report", "--columns", "sku,category,supplier,qty,unit_cost,value", "--sort", "value",
                            "--desc")
        self.assertEqual(result.out,
                         "sku         category     supplier  qty  unit_cost   value\n"
                         "----------  -----------  --------  ---  ---------  ------\n"
                         "CABLE-3G15  cable        NORD      250       0.85  212.50\n"
                         "GLOVE-L     safety       ACME       40       2.35   94.00\n"
                         "HELMET      safety       NORD        6      12.40   74.40\n"
                         "CABLE-3G15  cable        NORD       80       0.85   68.00\n"
                         "BOLT-M8     fasteners    ACME      500       0.12   60.00\n"
                         "TAPE-PVC    consumables  NORD       18       1.10   19.80\n"
                         "WASHER-M8   fasteners    ACME      900       0.02   18.00\n"
                         "BOLT-M8     fasteners    ACME      120       0.12   14.40\n"
                         "NUT-M8      fasteners    ACME      150       0.04    6.00\n")

    def test_sort_by_qty(self):
        result = self.stock("report", "--columns", "sku,qty", "--sort", "qty")
        self.assertEqual([int(line.split()[1]) for line in body(result.out)], [6, 18, 40, 80, 120, 150, 250, 500, 900])

    def test_sort_by_text_field(self):
        result = self.stock("report", "--columns", "sku,warehouse,bin", "--sort", "warehouse")
        self.assertEqual([line.split()[1] for line in body(result.out)], ["EAST"] * 3 + ["MAIN"] * 6)
        # Rows that tie keep the report's own order: SKU, then warehouse, then bin.
        self.assertEqual(first_words(result.out)[:3], ["BOLT-M8", "CABLE-3G15", "GLOVE-L"])

    def test_desc_keeps_ties_in_order(self):
        result = self.stock("report", "--columns", "sku,warehouse,bin", "--sort", "warehouse", "--desc")
        self.assertEqual(first_words(result.out)[:4], ["BOLT-M8", "CABLE-3G15", "HELMET", "NUT-M8"])

    def test_limit(self):
        result = self.stock("report", "--columns", "sku,value", "--sort", "value", "--desc", "--limit", "2")
        self.assertEqual(body(result.out), ["CABLE-3G15  212.50", "GLOVE-L      94.00"])

    def test_limit_zero_is_everything(self):
        self.assertEqual(len(body(self.stock("report", "--limit", "0").out)), 9)

    def test_filter_by_warehouse(self):
        result = self.stock("report", "--warehouse", "east", "--columns", "sku,bin,qty")
        self.assertEqual(result.out,
                         "sku         bin   qty\n"
                         "----------  ----  ---\n"
                         "BOLT-M8     R-01  120\n"
                         "CABLE-3G15  R-02   80\n"
                         "GLOVE-L     R-01   40\n")

    def test_filter_by_category(self):
        result = self.stock("report", "--category", "Safety", "--columns", "sku,qty")
        self.assertEqual(first_words(result.out), ["GLOVE-L", "HELMET"])

    def test_filter_by_supplier(self):
        result = self.stock("report", "--supplier", "nord", "--columns", "sku")
        self.assertEqual(first_words(result.out), ["CABLE-3G15", "CABLE-3G15", "HELMET", "TAPE-PVC"])

    def test_nothing_matches(self):
        result = self.stock("report", "--category", "paint", "--columns", "sku,qty")
        self.assertEqual(result.code, 0)
        self.assertEqual(result.out, "sku  qty\n---  ---\n")

    def test_columns_from_the_config(self):
        result = self.stock("--set", "report.columns=sku,qty", "--set", "report.sort=qty", "--set", "report.limit=2",
                            "report")
        self.assertEqual(result.out, "sku       qty\n--------  ---\nHELMET      6\nTAPE-PVC   18\n")

    def test_decimals_from_the_config(self):
        result = self.stock("--set", "display.decimals=3", "report", "--columns", "sku,unit_cost", "--limit", "1")
        self.assertEqual(body(result.out), ["BOLT-M8      0.120"])


class ReportFormatTest(StockroomTest):
    def test_csv(self):
        result = self.stock("report", "--format", "csv", "--limit", "3")
        self.assertEqual(result.out,
                         "sku,name,warehouse,bin,qty,unit,value\r\n"
                         "BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",EAST,R-01,120,ea,14.40\r\n"
                         "BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",MAIN,A-01,500,ea,60.00\r\n"
                         "CABLE-3G15,\"Installation cable 3G1.5 mm2, grey PVC sheath\",EAST,R-02,80,m,68.00\r\n")

    def test_csv_with_no_rows_is_the_header(self):
        result = self.stock("report", "--format", "csv", "--category", "paint", "--columns", "sku,qty")
        self.assertEqual(result.out, "sku,qty\r\n")

    def test_json(self):
        result = self.stock("report", "--format", "json", "--columns", "sku,qty,unit_cost,value", "--limit", "2")
        self.assertEqual(json.loads(result.out), [
            {"sku": "BOLT-M8", "qty": 120, "unit_cost": "0.1200", "value": "14.40"},
            {"sku": "BOLT-M8", "qty": 500, "unit_cost": "0.1200", "value": "60.00"},
        ])

    def test_json_supplier_may_be_missing(self):
        self.stock("item", "add", "ROPE-10", "--name", "Rope 10mm", "--category", "rigging", "--unit", "m")
        self.stock("receive", "ROPE-10", "30", "--to", "MAIN/B-01")
        result = self.stock("report", "--format", "json", "--columns", "sku,supplier", "--category", "rigging")
        self.assertEqual(json.loads(result.out), [{"sku": "ROPE-10", "supplier": None}])


class ReportErrorTest(StockroomTest):
    def test_unknown_sort_field(self):
        result = self.stock("report", "--sort", "colour")
        self.assertEqual((result.code, result.out), (2, ""))
        self.assertEqual(result.err, "stock: unknown field: colour\n")

    def test_unknown_column(self):
        result = self.stock("report", "--columns", "sku,colour,qty")
        self.assertEqual(result.code, 2)
        self.assertEqual(result.err, "stock: unknown field: colour\n")

    def test_negative_limit(self):
        result = self.stock("report", "--limit", "-1")
        self.assertEqual(result.code, 2)
        self.assertIn("must be zero or more", result.err)

    def test_unknown_warehouse(self):
        result = self.stock("report", "--warehouse", "WEST")
        self.assertEqual(result.code, 2)
        self.assertEqual(result.err, "stock: no such warehouse: WEST\n")

    def test_unknown_format(self):
        result = self.stock("report", "--format", "xml")
        self.assertEqual(result.code, 2)
        self.assertIn("invalid choice", result.err)
