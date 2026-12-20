from __future__ import annotations

from stockroom.services import reorder
from tests.helpers import StockroomTest


class SeasonsTest(StockroomTest):
    def test_a_season_counts_from_the_day_an_order_would_arrive(self):
        # NUT-M8 (ACME, 5 days + 2): an order placed on 14 March arrives on 21 March.
        self.assertEqual(self.stock("reorder", "add", "NUT-M8", "--from", "2026-03-21", "--until", "2026-03-31",
                                    "--point", "0", "--qty", "0").code, 0)
        self.assertEqual([s.item.sku for s in reorder.suggestions(self.conn, self.config())], ["TAPE-PVC"])
