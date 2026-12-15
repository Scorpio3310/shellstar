"""#212: moves and the per-warehouse balance in `stock history`."""

from __future__ import annotations

import json

from tests.helpers import StockroomTest


class Issue212Test(StockroomTest):
    def test_moved_units_are_counted_once(self):
        self.assertEqual(self.stock("move", "BOLT-M8", "100", "--from", "MAIN/A-01", "--to", "EAST/R-01").code, 0)
        main = json.loads(self.stock("history", "BOLT-M8", "--warehouse", "MAIN", "--format", "json").out)
        east = json.loads(self.stock("history", "BOLT-M8", "--warehouse", "EAST", "--format", "json").out)
        self.assertEqual((main[-1]["balance"], east[-1]["balance"]), (400, 220))
        self.assertEqual(main[-1]["balance"] + east[-1]["balance"], 620)
