from __future__ import annotations

import os

from stockroom import db
from stockroom.services import inventory
from tests.helpers import StockroomTest


class ExportTest(StockroomTest):
    def test_items(self):
        result = self.stock("export", "items")
        self.assertEqual(result.code, 0, result.err)
        lines = result.out.split("\r\n")
        self.assertEqual(lines[0], "sku,name,category,unit,supplier,unit_cost,reorder_point,reorder_qty")
        self.assertEqual(lines[1], "BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",fasteners,ea,ACME,0.1200,200,1000")
        self.assertEqual(lines[4], "HELMET,Safety helmet EN 397 white,safety,ea,NORD,12.4000,0,0")
        self.assertEqual(lines[-1], "")
        self.assertEqual(len(lines), 9)

    def test_stock(self):
        result = self.stock("export", "stock")
        self.assertEqual(result.out.split("\r\n")[:4],
                         ["sku,location,qty", "BOLT-M8,EAST/R-01,120", "BOLT-M8,MAIN/A-01,500", "CABLE-3G15,EAST/R-02,80"])

    def test_movements(self):
        inventory.receive(self.conn, "HELMET", 4, "MAIN/B-01", unit_cost="11.90", reference="PO-77",
                          note='box marked "fragile"')
        result = self.stock("export", "movements")
        self.assertEqual(result.out.split("\r\n")[-2],
                         '10,2026-03-14T12:00:00Z,receive,HELMET,4,,MAIN/B-01,11.9000,PO-77,"box marked ""fragile"""')

    def test_to_a_file(self):
        path = os.path.join(self.folder, "items.csv")
        result = self.stock("export", "items", "--out", path)
        self.assertEqual((result.code, result.out), (0, ""))
        self.assertEqual(result.err, "exported 7 items to %s\n" % path)
        with open(path, "rb") as handle:
            data = handle.read()
        self.assertTrue(data.startswith(b"sku,name,category,unit,supplier,unit_cost,reorder_point,reorder_qty\r\nBOLT-M8,"))

    def test_items_and_stock_read_back(self):
        items = os.path.join(self.folder, "items.csv")
        stock = os.path.join(self.folder, "stock.csv")
        self.stock("export", "items", "--out", items)
        self.stock("export", "stock", "--out", stock)
        copy = os.path.join(self.folder, "copy.db")
        db.connect(copy, create=True).close()
        for argv in (["supplier", "add", "ACME", "--name", "Acme"], ["supplier", "add", "NORD", "--name", "Nordic"],
                     ["warehouse", "add", "MAIN", "--name", "Main"], ["warehouse", "add", "EAST", "--name", "East"],
                     ["bin", "add", "MAIN/A-01"], ["bin", "add", "MAIN/A-02"], ["bin", "add", "MAIN/B-01"],
                     ["bin", "add", "EAST/R-01"], ["bin", "add", "EAST/R-02"],
                     ["import", "items", items], ["import", "stock", stock]):
            result = self.stock(*argv, db=copy)
            self.assertEqual(result.code, 0, (argv, result.err))
        self.assertEqual(self.stock("export", "stock", db=copy).out, self.stock("export", "stock").out)
        self.assertEqual(self.stock("export", "items", db=copy).out, self.stock("export", "items").out)

    def test_unknown_export(self):
        result = self.stock("export", "suppliers")
        self.assertEqual(result.code, 2)
        self.assertIn("invalid choice: 'suppliers'", result.err)
