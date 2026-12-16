from __future__ import annotations

import json

from stockroom.model import Location
from stockroom.repo import items as item_repo
from stockroom.repo import stock as stock_repo
from tests.helpers import StockroomTest


class StockCommandTest(StockroomTest):
    def level(self, sku, location):
        return stock_repo.level(self.conn, sku, Location.parse(location))

    def test_receive(self):
        result = self.stock("receive", "helmet", "4", "--to", "main/b-01", "--cost", "11.90", "--ref", "PO-77")
        self.assertEqual((result.code, result.out), (0, "received 4 HELMET into MAIN/B-01\n"))
        self.assertEqual(self.level("HELMET", "MAIN/B-01"), 10)
        # (6 x 12.40 + 4 x 11.90) / 10
        self.assertEqual(str(item_repo.get(self.conn, "HELMET").unit_cost), "12.2000")

    def test_receive_at_the_last_price(self):
        self.stock("--set", "stock.costing=last", "receive", "HELMET", "4", "--to", "MAIN/B-01", "--cost", "11.90")
        self.assertEqual(str(item_repo.get(self.conn, "HELMET").unit_cost), "11.9000")

    def test_ship(self):
        result = self.stock("ship", "BOLT-M8", "120", "--from", "EAST/R-01", "--ref", "SO-1002")
        self.assertEqual(result.out, "shipped 120 BOLT-M8 from EAST/R-01\n")
        self.assertEqual(self.level("BOLT-M8", "EAST/R-01"), 0)
        self.assertNotIn("EAST/R-01", [str(level.location) for level in stock_repo.levels(self.conn, sku="BOLT-M8")])

    def test_ship_more_than_the_bin_holds(self):
        result = self.stock("ship", "BOLT-M8", "121", "--from", "EAST/R-01")
        self.assertEqual((result.code, result.out), (2, ""))
        self.assertEqual(result.err, "stock: not enough BOLT-M8 in EAST/R-01: 120 on hand, 121 requested\n")
        self.assertEqual(self.level("BOLT-M8", "EAST/R-01"), 120)

    def test_ship_below_zero_when_allowed(self):
        result = self.stock("--set", "stock.allow_negative=true", "ship", "HELMET", "8", "--from", "MAIN/B-01")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(self.level("HELMET", "MAIN/B-01"), -2)

    def test_move(self):
        result = self.stock("move", "WASHER-M8", "300", "--from", "MAIN/A-02", "--to", "EAST/R-02")
        self.assertEqual(result.out, "moved 300 WASHER-M8 from MAIN/A-02 to EAST/R-02\n")
        self.assertEqual((self.level("WASHER-M8", "MAIN/A-02"), self.level("WASHER-M8", "EAST/R-02")), (600, 300))

    def test_move_to_the_same_bin(self):
        result = self.stock("move", "WASHER-M8", "1", "--from", "MAIN/A-02", "--to", "main/a-02")
        self.assertEqual(result.err, "stock: to: the bins must differ: MAIN/A-02\n")

    def test_adjust(self):
        result = self.stock("adjust", "TAPE-PVC", "15", "--bin", "MAIN/A-02", "--reason", "water damage")
        self.assertEqual(result.out, "adjusted TAPE-PVC in MAIN/A-02 by -3\n")
        result = self.stock("adjust", "TAPE-PVC", "15", "--bin", "MAIN/A-02", "--reason", "again")
        self.assertEqual(result.out, "no change: MAIN/A-02 already holds 15 of TAPE-PVC\n")

    def test_adjust_needs_a_reason(self):
        result = self.stock("adjust", "TAPE-PVC", "15", "--bin", "MAIN/A-02", "--reason", "  ")
        self.assertEqual(result.err, "stock: reason: an adjustment needs a reason\n")

    def test_count(self):
        result = self.stock("count", "GLOVE-L", "37", "--bin", "EAST/R-01")
        self.assertEqual(result.out, "counted 37 GLOVE-L in EAST/R-01 (expected 40, variance -3)\n")
        result = self.stock("count", "GLOVE-L", "37", "--bin", "EAST/R-01")
        self.assertEqual(result.out, "counted 37 GLOVE-L in EAST/R-01 (expected 37, no variance)\n")
        kinds = [row["kind"] for row in json.loads(self.stock("movements", "--sku", "GLOVE-L", "--format", "json").out)]
        self.assertEqual(kinds, ["receive", "count", "count"])

    def test_bad_quantities(self):
        for argv, message in ((["receive", "HELMET", "0", "--to", "MAIN/B-01"], "qty: must be more than zero: 0"),
                              (["receive", "HELMET", "2.5", "--to", "MAIN/B-01"], "qty: not a whole number: '2.5'"),
                              (["adjust", "HELMET", "-1", "--bin", "MAIN/B-01", "--reason", "x"],
                               "to: must be zero or more: -1")):
            result = self.stock(*argv)
            self.assertEqual((result.code, result.err), (2, "stock: %s\n" % message), argv)

    def test_unknown_item_and_bin(self):
        self.assertEqual(self.stock("receive", "NOPE", "1", "--to", "MAIN/A-01").err, "stock: no such item: NOPE\n")
        self.assertEqual(self.stock("receive", "HELMET", "1", "--to", "MAIN/Z-09").err,
                         "stock: no such bin: MAIN/Z-09\n")

    def test_retired_items_take_no_stock(self):
        self.stock("item", "add", "OLD-1", "--name", "Old clamp", "--category", "fasteners")
        self.stock("item", "retire", "OLD-1")
        self.assertEqual(self.stock("receive", "OLD-1", "1", "--to", "MAIN/A-01").err,
                         "stock: no such active item: OLD-1\n")
