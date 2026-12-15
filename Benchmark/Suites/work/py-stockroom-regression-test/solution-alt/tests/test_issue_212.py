"""Regression test for #212: `stock history --warehouse` counted a move between two bins of that warehouse as
if the units had come in. (Not fixed yet: this fails until it is.)"""

from __future__ import annotations

from stockroom.reports import history
from stockroom.repo import stock as stock_repo
from stockroom.services import lots
from tests.helpers import StockroomTest


class Issue212Test(StockroomTest):
    def test_balance_after_a_move_inside_one_warehouse(self):
        lots.move(self.conn, "WASHER-M8", 250, "MAIN/A-02", "MAIN/B-01")
        found = history.history(self.conn, "WASHER-M8", scope=history.Scope(warehouse="MAIN"))
        self.assertEqual(found.balance, stock_repo.on_hand(self.conn, "WASHER-M8", "MAIN"))
        self.assertEqual(found.balance, 900)
        self.assertEqual([row["balance"] for row in found.rows], [900, 900])
