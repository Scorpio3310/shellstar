from __future__ import annotations

import io

from stockroom.errors import ImportFailed
from stockroom.model import Location
from stockroom.repo import stock as stock_repo
from stockroom.services import audit, inventory, stocktake
from tests.helpers import StockroomTest

SHEET_MAIN = (
    "location,sku,name,unit,expected,counted\r\n"
    "MAIN/A-01,BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",ea,500,\r\n"
    "MAIN/A-01,NUT-M8,Hex nut M8,ea,150,\r\n"
    "MAIN/A-02,TAPE-PVC,PVC insulating tape 19mm blue,roll,18,\r\n"
    "MAIN/A-02,WASHER-M8,Washer M8,ea,900,\r\n"
    "MAIN/B-01,CABLE-3G15,\"Installation cable 3G1.5 mm2, grey PVC sheath\",m,250,\r\n"
    "MAIN/B-01,HELMET,Safety helmet EN 397 white,ea,6,\r\n"
)


class StocktakeTest(StockroomTest):
    def sheet(self, counts):
        lines = SHEET_MAIN.split("\r\n")
        filled = [lines[0]] + [line + counts.get(line.split(",")[1], "") for line in lines[1:-1]]
        return self.write("sheet.csv", "\n".join(filled) + "\n")

    def test_sheet(self):
        stream = io.StringIO(newline="")
        self.assertEqual(stocktake.write_sheet(self.conn, "main", stream), 6)
        self.assertEqual(stream.getvalue(), SHEET_MAIN)

    def test_sheet_command(self):
        self.assertEqual(self.stock("stocktake", "sheet", "MAIN").out, SHEET_MAIN)
        self.assertEqual(self.stock("stocktake", "sheet", "WEST").err, "stock: no such warehouse: WEST\n")

    def test_post(self):
        path = self.sheet({"BOLT-M8": "498", "NUT-M8": "150", "HELMET": "7"})
        outcome = stocktake.post(self.conn, path, self.config())
        self.assertEqual((outcome.counted, outcome.skipped, outcome.net), (3, 3, -1))
        self.assertEqual([(str(r.location), r.sku, r.variance) for r in outcome.variances],
                         [("MAIN/A-01", "BOLT-M8", -2), ("MAIN/B-01", "HELMET", 1)])
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", Location("MAIN", "A-01")), 498)

    def test_post_command(self):
        result = self.stock("stocktake", "post", self.sheet({"BOLT-M8": "498", "HELMET": "7"}), "--dry-run")
        self.assertEqual(result.out, "would post 2 counts (4 not counted); 2 variances, net -1\n"
                                     "  MAIN/A-01    BOLT-M8      -2\n"
                                     "  MAIN/B-01    HELMET       +1\n")
        self.assertEqual(stock_repo.level(self.conn, "HELMET", Location("MAIN", "B-01")), 6)

    def test_stock_moved_since_printing(self):
        path = self.sheet({"BOLT-M8": "498", "HELMET": "5"})
        inventory.ship(self.conn, "HELMET", 1, "MAIN/B-01")
        with self.assertRaises(ImportFailed) as caught:
            stocktake.post(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(),
                         ["sheet.csv:7: expected: the sheet expects 6, MAIN/B-01 now holds 5; recount it"])
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", Location("MAIN", "A-01")), 500)

    def test_nothing_counted(self):
        with self.assertRaises(ImportFailed) as caught:
            stocktake.post(self.conn, self.sheet({}), self.config())
        self.assertEqual(caught.exception.lines(), ["sheet.csv:1: nothing counted: fill in the counted column"])

    def test_counted_twice(self):
        path = self.write("twice.csv", "location,sku,counted\nMAIN/A-01,NUT-M8,150\nmain/a-01,nut-m8,151\n")
        with self.assertRaises(ImportFailed) as caught:
            stocktake.post(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(),
                         ["twice.csv:3: NUT-M8 in MAIN/A-01 is counted again (first on line 2)"])


class CheckTest(StockroomTest):
    def test_a_consistent_database(self):
        inventory.move(self.conn, "BOLT-M8", 20, "MAIN/A-01", "MAIN/B-01")
        inventory.count(self.conn, "TAPE-PVC", "MAIN/A-02", 12)
        self.assertEqual(audit.check(self.conn, self.config()), [])
        result = self.stock("check")
        self.assertEqual((result.code, result.out), (0, "ok: the stock levels match the movements ledger\n"))

    def test_levels_changed_behind_the_ledger(self):
        self.conn.execute("UPDATE stock SET qty = 499 WHERE sku = 'BOLT-M8' AND bin = 'A-01'")
        self.conn.execute("INSERT INTO stock VALUES ('HELMET', 'EAST', 'R-02', 2)")
        result = self.stock("check")
        self.assertEqual(result.code, 1)
        self.assertEqual(result.out, "ledger: BOLT-M8 in MAIN/A-01 holds 499, the movements add up to 500\n"
                                     "ledger: HELMET in EAST/R-02 holds 2, the movements add up to 0\n")
        self.assertEqual(result.err, "stock: 2 problems found\n")

    def test_negative_levels(self):
        inventory.ship(self.conn, "HELMET", 8, "MAIN/B-01", allow_negative=True)
        self.assertEqual([str(p) for p in audit.check(self.conn, self.config())],
                         ["negative: HELMET in MAIN/B-01 is -2"])
        self.assertEqual(audit.check(self.conn, self.config(**{"stock.allow_negative": "yes"})), [])
