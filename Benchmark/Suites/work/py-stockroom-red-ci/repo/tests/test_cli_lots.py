from __future__ import annotations

import json

from stockroom.model import Location
from stockroom.repo import lots as lot_repo
from stockroom.repo import stock as stock_repo
from stockroom.services import catalog, inventory, lots
from tests.helpers import StockroomTest

A02 = Location("MAIN", "A-02")
R02 = Location("EAST", "R-02")


class LotCommandTest(StockroomTest):
    def setUp(self):
        super().setUp()
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml, food-safe, mould resistant",
                         "consumables", supplier="NORD", unit_cost="4.20", reorder_point=24, reorder_qty=48)
        lots.track(self.conn, "SEAL-W")

    def ok(self, *argv):
        result = self.stock(*argv)
        self.assertEqual((result.code, result.err), (0, ""), argv)
        return result.out

    def stock_three_lots(self):
        inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 12, R02, lot="2401", expires="2026-03-10")
        inventory.receive(self.conn, "SEAL-W", 36, A02, lot="2409", expires="2026-09-30")

    def test_receive_ship_and_move_name_their_lots(self):
        self.assertEqual(self.ok("receive", "seal-w", "24", "--to", "MAIN/A-02", "--lot", "2403", "--expires",
                                 "2026-03-31"), "received 24 SEAL-W lot 2403 into MAIN/A-02\n")
        self.ok("receive", "SEAL-W", "36", "--to", "MAIN/A-02", "--lot", "2409", "--expires", "2026-09-30")
        self.assertEqual(self.ok("ship", "SEAL-W", "30", "--from", "MAIN/A-02", "--ref", "SO-2210"),
                         "shipped 30 SEAL-W from MAIN/A-02: lot 2403 24, lot 2409 6\n")
        self.assertEqual(self.ok("move", "SEAL-W", "10", "--from", "MAIN/A-02", "--to", "MAIN/B-01", "--lot", "2409"),
                         "moved 10 SEAL-W from MAIN/A-02 to MAIN/B-01: lot 2409 10\n")
        self.assertEqual(self.ok("ship", "BOLT-M8", "20", "--from", "MAIN/A-01"), "shipped 20 BOLT-M8 from MAIN/A-01\n")

    def test_adjust_and_count_one_lot(self):
        self.stock_three_lots()
        self.assertEqual(self.ok("adjust", "SEAL-W", "30", "--bin", "MAIN/A-02", "--reason", "found a box", "--lot",
                                 "2403"), "adjusted SEAL-W lot 2403 in MAIN/A-02 by +6\n")
        self.assertEqual(self.ok("adjust", "SEAL-W", "30", "--bin", "main/a-02", "--reason", "again", "--lot", "2403"),
                         "no change: MAIN/A-02 already holds 30 of SEAL-W lot 2403\n")
        self.assertEqual(self.ok("count", "SEAL-W", "0", "--bin", "EAST/R-02", "--lot", "2401"),
                         "counted 0 SEAL-W lot 2401 in EAST/R-02 (expected 12, variance -12)\n")
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", R02), 0)

    def test_what_a_lot_is_needed_for(self):
        self.stock_three_lots()
        result = self.stock("receive", "SEAL-W", "1", "--to", "MAIN/A-02")
        self.assertEqual((result.code, result.err), (2, "stock: lot: SEAL-W is tracked by lot: say which lot\n"))
        result = self.stock("ship", "SEAL-W", "13", "--from", "EAST/R-02")
        self.assertEqual((result.code, result.err),
                         (2, "stock: not enough SEAL-W in EAST/R-02 (12 past their date): 0 on hand, 13 requested\n"))
        self.assertEqual(self.ok("ship", "SEAL-W", "12", "--from", "EAST/R-02", "--lot", "2401", "--note", "disposal"),
                         "shipped 12 SEAL-W from EAST/R-02: lot 2401 12\n")
        result = self.stock("receive", "NUT-M8", "1", "--to", "MAIN/A-01", "--lot", "N1")
        self.assertEqual((result.code, result.err), (2, "stock: lot: NUT-M8 does not track lots\n"))

    def test_tracking(self):
        self.assertEqual(self.ok("lot", "track", "bolt-m8", "--lot", "opening", "--expires", "2030-01-01"),
                         "BOLT-M8 tracks lots; its stock on hand is lot OPENING\n")
        result = self.stock("lot", "track", "NUT-M8", "--expires", "2030-01-01")
        self.assertEqual((result.code, result.err), (2, "stock: --expires goes with --lot\n"))
        result = self.stock("lot", "track", "NUT-M8")
        self.assertEqual((result.code, result.err),
                         (2, "stock: lot: NUT-M8 holds 150; say which lot that stock is (--lot)\n"))
        self.assertEqual(self.ok("lot", "untrack", "BOLT-M8"), "BOLT-M8 no longer tracks lots\n")
        self.assertEqual(lot_repo.levels(self.conn, sku="BOLT-M8"), [])

    def test_lot_list(self):
        self.stock_three_lots()
        self.ok("lot", "track", "BOLT-M8", "--lot", "OPENING", "--expires", "2030-01-01")
        self.assertEqual(self.ok("lot", "list", "--format", "csv"),
                         "sku,lot,expires,days_left,warehouse,bin,qty\r\n"
                         "BOLT-M8,OPENING,2030-01-01,1389,EAST,R-01,120\r\n"
                         "BOLT-M8,OPENING,2030-01-01,1389,MAIN,A-01,500\r\n"
                         "SEAL-W,2401,2026-03-10,-4,EAST,R-02,12\r\n"
                         "SEAL-W,2403,2026-03-31,17,MAIN,A-02,24\r\n"
                         "SEAL-W,2409,2026-09-30,200,MAIN,A-02,36\r\n")
        self.assertEqual(self.ok("lot", "list", "seal-w", "--warehouse", "main"),
                         "sku     lot   expires     days_left  warehouse  bin   qty\n"
                         "------  ----  ----------  ---------  ---------  ----  ---\n"
                         "SEAL-W  2403  2026-03-31         17  MAIN       A-02   24\n"
                         "SEAL-W  2409  2026-09-30        200  MAIN       A-02   36\n")
        self.assertEqual(self.stock("lot", "list", "NOPE").err, "stock: no such item: NOPE\n")

    def test_expiring(self):
        self.stock_three_lots()
        self.assertEqual(self.ok("expiring"),
                         "expires     days_left  sku     name                              lot   location   qty   value\n"
                         "----------  ---------  ------  --------------------------------  ----  ---------  ---  ------\n"
                         "2026-03-10         -4  SEAL-W  Silicone sealant white 310ml,...  2401  EAST/R-02   12   50.40\n"
                         "2026-03-31         17  SEAL-W  Silicone sealant white 310ml,...  2403  MAIN/A-02   24  100.80\n"
                         "total value: 151.20 EUR\n")
        self.assertEqual(self.ok("expiring", "--within", "0").splitlines()[2:],
                         ["2026-03-10         -4  SEAL-W  Silicone sealant white 310ml,...  2401  EAST/R-02   12  50.40",
                          "total value: 50.40 EUR"])
        self.assertEqual(len(self.ok("expiring", "--within", "365", "--warehouse", "MAIN").splitlines()), 5)

    def test_expiring_for_scripts(self):
        self.stock_three_lots()
        found = json.loads(self.ok("expiring", "--within", "20", "--format", "json"))
        self.assertEqual(found[1], {"expires": "2026-03-31", "days_left": 17, "sku": "SEAL-W",
                                    "name": "Silicone sealant white 310ml, food-safe, mould resistant", "lot": "2403",
                                    "location": "MAIN/A-02", "qty": 24, "value": "100.80"})
        self.assertEqual(self.ok("expiring", "--format", "csv").splitlines()[0],
                         "expires,days_left,sku,name,lot,location,qty,value")

    def test_nothing_expiring(self):
        self.assertEqual(self.ok("expiring", "--within", "7"), "nothing expires within 7 days\n")
        self.assertEqual(self.ok("expiring", "--format", "json"), "[]\n")
        result = self.stock("expiring", "--within", "-1")
        self.assertEqual(result.code, 2)
        self.assertTrue(result.err.startswith("stock: argument --within: must be zero or more: -1\n"), result.err)


class LotStocktakeTest(StockroomTest):
    def setUp(self):
        super().setUp()
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables", unit_cost="4.20")
        lots.track(self.conn, "SEAL-W")
        inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 36, A02, lot="2409", expires="2026-09-30")

    def test_the_sheet_has_a_lot_column_where_lots_are_held(self):
        self.assertEqual(self.stock("stocktake", "sheet", "MAIN").out.splitlines()[:6], [
            "location,sku,lot,name,unit,expected,counted",
            "MAIN/A-01,BOLT-M8,,\"Hex bolt M8 x 40, zinc plated\",ea,500,",
            "MAIN/A-01,NUT-M8,,Hex nut M8,ea,150,",
            "MAIN/A-02,SEAL-W,2403,Silicone sealant white 310ml,ea,24,",
            "MAIN/A-02,SEAL-W,2409,Silicone sealant white 310ml,ea,36,",
            "MAIN/A-02,TAPE-PVC,,PVC insulating tape 19mm blue,roll,18,",
        ])
        self.assertEqual(self.stock("stocktake", "sheet", "EAST").out.splitlines()[0],
                         "location,sku,name,unit,expected,counted")

    def test_posting_counts_lot_by_lot(self):
        path = self.write("sheet.csv", "location,sku,lot,name,unit,expected,counted\n"
                                       "MAIN/A-02,SEAL-W,2403,Silicone sealant,ea,24,22\n"
                                       "MAIN/A-02,SEAL-W,2409,Silicone sealant,ea,36,36\n"
                                       "MAIN/A-02,TAPE-PVC,,PVC tape,roll,18,\n")
        result = self.stock("stocktake", "post", path)
        self.assertEqual(result.out, "posted 2 counts (1 not counted); 1 variance, net -2\n"
                                     "  MAIN/A-02    SEAL-W       -2\n")
        self.assertEqual([(level.lot.code, level.qty) for level in lot_repo.in_bin(self.conn, "SEAL-W", A02)],
                         [("2403", 22), ("2409", 36)])
        self.assertEqual(self.stock("check").out, "ok: the stock levels match the movements ledger\n")

    def test_a_lot_counted_twice_or_left_out(self):
        path = self.write("sheet.csv", "location,sku,lot,expected,counted\n"
                                       "MAIN/A-02,SEAL-W,2403,24,22\n"
                                       "MAIN/A-02,SEAL-W,,,60\n"
                                       "MAIN/A-02,SEAL-W,2403,24,24\n")
        result = self.stock("stocktake", "post", path)
        self.assertEqual(result.err, "stock: sheet.csv:3: lot: SEAL-W is tracked by lot: say which lot\n"
                                     "stock: sheet.csv:4: SEAL-W lot 2403 in MAIN/A-02 is counted again "
                                     "(first on line 2)\n")
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 60)


class LotDeliveryCommandTest(StockroomTest):
    def setUp(self):
        super().setUp()
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables", supplier="NORD",
                         unit_cost="4.20")
        lots.track(self.conn, "SEAL-W")
        for argv in (("po", "new", "NORD"), ("po", "add", "PO-2026-0001", "SEAL-W", "48"),
                     ("po", "send", "PO-2026-0001")):
            self.assertEqual(self.stock(*argv).code, 0)

    def test_po_receive_with_lots(self):
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-02", "--lot", "seal-w=2411", "--expires",
                            "SEAL-W=2026-11-30")
        self.assertEqual((result.code, result.out), (0, "PO-2026-0001 is received in full\n"))
        self.assertEqual(lot_repo.get(self.conn, "SEAL-W", "2411").expires_on, "2026-11-30")

    def test_po_receive_lot_options(self):
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-02", "--lot", "SEAL-W")
        self.assertEqual((result.code, result.err), (2, "stock: a lot is SKU=LOT, not 'SEAL-W'\n"))
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-02", "--lot", "SEAL-W=2411",
                            "--expires", "2026-11-30")
        self.assertEqual((result.code, result.err), (2, "stock: an expiry date is SKU=DATE, not '2026-11-30'\n"))
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-02")
        self.assertEqual((result.code, result.err), (2, "stock: lot: SEAL-W is tracked by lot: say which lot\n"))
