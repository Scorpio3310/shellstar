from __future__ import annotations

import json
from decimal import Decimal

from stockroom.reports import valuation
from stockroom.services import inventory
from tests.helpers import StockroomTest


class ValuationTest(StockroomTest):
    def test_table_and_total(self):
        result = self.stock("valuation")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "sku         name                              category     qty  unit_cost   value\n"
                         "----------  --------------------------------  -----------  ---  ---------  ------\n"
                         "BOLT-M8     Hex bolt M8 x 40, zinc plated     fasteners    620       0.12   74.40\n"
                         "CABLE-3G15  Installation cable 3G1.5 mm2,...  cable        330       0.85  280.50\n"
                         "GLOVE-L     Work gloves, nitrile coated, ...  safety        40       2.35   94.00\n"
                         "HELMET      Safety helmet EN 397 white        safety         6      12.40   74.40\n"
                         "NUT-M8      Hex nut M8                        fasteners    150       0.04    6.00\n"
                         "TAPE-PVC    PVC insulating tape 19mm blue     consumables   18       1.10   19.80\n"
                         "WASHER-M8   Washer M8                         fasteners    900       0.02   18.00\n"
                         "total value: 567.10 EUR\n")

    def test_one_warehouse(self):
        result = self.stock("valuation", "--warehouse", "EAST")
        self.assertEqual(result.out.splitlines()[2:],
                         ["BOLT-M8     Hex bolt M8 x 40, zinc plated     fasteners  120       0.12  14.40",
                          "CABLE-3G15  Installation cable 3G1.5 mm2,...  cable       80       0.85  68.00",
                          "GLOVE-L     Work gloves, nitrile coated, ...  safety      40       2.35  94.00",
                          "total value: 176.40 EUR"])

    def test_value_is_rounded_once_per_item(self):
        self.stock("item", "add", "SCREW-3", "--name", "Wood screw 3x16", "--category", "fasteners", "--cost", "0.0125")
        inventory.receive(self.conn, "SCREW-3", 2, "MAIN/A-01")
        inventory.receive(self.conn, "SCREW-3", 2, "EAST/R-01")
        rows = {row["sku"]: row for row in valuation.rows(self.conn)}
        # 4 x 0.0125 = 0.05; per bin it would be 0.025 -> 0.03, twice.
        self.assertEqual(rows["SCREW-3"]["value"], Decimal("0.05"))

    def test_currency_from_the_config(self):
        result = self.stock("--set", "display.currency=CHF", "valuation", "--category", "safety")
        self.assertEqual(result.out.splitlines()[-1], "total value: 168.40 CHF")

    def test_json_has_no_total_line(self):
        result = self.stock("valuation", "--format", "json", "--category", "cable")
        self.assertEqual(json.loads(result.out), [
            {"sku": "CABLE-3G15", "name": "Installation cable 3G1.5 mm2, grey PVC sheath", "category": "cable",
             "qty": 330, "unit_cost": "0.8500", "value": "280.50"}])

    def test_csv(self):
        result = self.stock("valuation", "--format", "csv", "--category", "safety")
        self.assertEqual(result.out,
                         "sku,name,category,qty,unit_cost,value\r\n"
                         "GLOVE-L,\"Work gloves, nitrile coated, size L\",safety,40,2.35,94.00\r\n"
                         "HELMET,Safety helmet EN 397 white,safety,6,12.40,74.40\r\n")
