"""#212: a move between two bins of one warehouse shows up in that warehouse's history as +qty."""

from __future__ import annotations

import json

from tests.helpers import StockroomTest


class Issue212Test(StockroomTest):
    def test_move_inside_the_warehouse_shows_no_change(self):
        self.assertEqual(self.stock("move", "NUT-M8", "50", "--from", "MAIN/A-01", "--to", "MAIN/B-01").code, 0)
        rows = json.loads(self.stock("history", "NUT-M8", "--warehouse", "MAIN", "--format", "json").out)
        moves = [row for row in rows if row["kind"] == "move"]
        self.assertEqual([row["change"] for row in moves], [0])
