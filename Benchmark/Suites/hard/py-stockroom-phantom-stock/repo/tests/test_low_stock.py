from __future__ import annotations

import json

from stockroom.services import inventory
from tests.helpers import StockroomTest


class LowStockTest(StockroomTest):
    def test_table(self):
        result = self.stock("low-stock")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "sku       name                           supplier  on_hand  on_order  reorder_point  shortfall"
                         "  suggest  lead_days\n"
                         "--------  -----------------------------  --------  -------  --------  -------------  ---------"
                         "  -------  ---------\n"
                         "NUT-M8    Hex nut M8                     ACME          150         0            200         50"
                         "     1050          7\n"
                         "TAPE-PVC  PVC insulating tape 19mm blue  NORD           18         0             20          2"
                         "       42          9\n")

    def test_long_names_are_clipped(self):
        inventory.ship(self.conn, "CABLE-3G15", 240, "MAIN/B-01")
        lines = self.stock("low-stock").out.splitlines()
        self.assertEqual([line.split()[0] for line in lines[2:]], ["NUT-M8", "CABLE-3G15", "TAPE-PVC"])
        self.assertTrue(lines[3].startswith("CABLE-3G15  Installation cable 3G1.5 mm2,...  NORD"), lines[3])

    def test_one_warehouse_counts_only_its_stock(self):
        result = self.stock("low-stock", "--warehouse", "EAST", "--format", "json")
        # NUT-M8 and TAPE-PVC have nothing in EAST; the furthest below its reorder point comes first.
        self.assertEqual([row["sku"] for row in json.loads(result.out)], ["NUT-M8", "BOLT-M8", "CABLE-3G15", "TAPE-PVC"])

    def test_supplier(self):
        result = self.stock("low-stock", "--supplier", "acme", "--format", "csv")
        self.assertEqual(result.out,
                         "sku,name,supplier,on_hand,on_order,reorder_point,shortfall,suggest,lead_days\r\n"
                         "NUT-M8,Hex nut M8,ACME,150,0,200,50,1050,7\r\n")

    def test_nothing_to_reorder(self):
        inventory.receive(self.conn, "NUT-M8", 100, "MAIN/A-01")
        inventory.receive(self.conn, "TAPE-PVC", 10, "MAIN/A-02")
        result = self.stock("low-stock")
        self.assertEqual(result.out, "nothing to reorder\n")
        self.assertEqual(self.stock("low-stock", "--format", "json").out, "[]\n")

    def test_pack_size_from_the_config(self):
        result = self.stock("--set", "reorder.pack_size=25", "low-stock", "--format", "json")
        self.assertEqual([row["suggest"] for row in json.loads(result.out)], [1050, 50])
