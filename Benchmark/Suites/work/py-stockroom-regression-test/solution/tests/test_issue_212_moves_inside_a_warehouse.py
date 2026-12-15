"""Issue #212: in a warehouse's history, a move between two of its bins was counted as units arriving.

The fix comes in another change; until then this test fails.
"""

from __future__ import annotations

import json

from tests.helpers import StockroomTest


class MoveInsideAWarehouseTest(StockroomTest):
    def history(self, *argv: str) -> list:
        result = self.stock("history", "BOLT-M8", "--format", "json", *argv)
        self.assertEqual(result.code, 0, result.err)
        return json.loads(result.out)

    def test_a_move_between_two_bins_of_the_warehouse_changes_nothing(self):
        before = self.history("--warehouse", "MAIN")[-1]["balance"]
        result = self.stock("move", "BOLT-M8", "200", "--from", "MAIN/A-01", "--to", "MAIN/A-02")
        self.assertEqual(result.code, 0, result.err)
        rows = self.history("--warehouse", "MAIN")
        self.assertEqual((rows[-1]["kind"], rows[-1]["from"], rows[-1]["to"]), ("move", "MAIN/A-01", "MAIN/A-02"))
        self.assertEqual(rows[-1]["change"], 0)
        self.assertEqual(rows[-1]["balance"], before)
        self.assertEqual(before, 500)

    def test_the_on_hand_line_agrees_with_the_stock_report(self):
        self.stock("move", "BOLT-M8", "200", "--from", "MAIN/A-01", "--to", "MAIN/A-02")
        result = self.stock("history", "BOLT-M8", "--warehouse", "MAIN")
        self.assertEqual(result.out.splitlines()[-1], "on hand in MAIN: 500 ea")
