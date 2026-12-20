from __future__ import annotations

import json

from tests.helpers import StockroomTest


class ReorderRulesTest(StockroomTest):
    def test_add_list_remove(self):
        result = self.stock("reorder", "add", "tape-pvc", "--from", "2026-04-01", "--until", "2026-04-30",
                            "--point", "40", "--qty", "80")
        self.assertEqual((result.code, result.out),
                         (0, "added rule 1 for TAPE-PVC: 2026-04-01 to 2026-04-30, reorder at 40 (order 80)\n"))
        self.assertEqual(json.loads(self.stock("reorder", "list", "--format", "json").out),
                         [{"id": 1, "sku": "TAPE-PVC", "from": "2026-04-01", "until": "2026-04-30",
                           "reorder_point": 40, "reorder_qty": 80}])
        self.assertEqual(self.stock("reorder", "remove", "1").out, "removed rule 1 for TAPE-PVC\n")
        self.assertEqual(self.stock("reorder", "list").out, "no reorder rules\n")

    def test_rules_of_one_item_do_not_overlap(self):
        self.stock("reorder", "add", "NUT-M8", "--from", "2026-04-01", "--until", "2026-04-30", "--point", "1",
                   "--qty", "1")
        result = self.stock("reorder", "add", "NUT-M8", "--from", "2026-04-30", "--until", "2026-05-31",
                            "--point", "1", "--qty", "1")
        self.assertEqual((result.code, result.err),
                         (2, "stock: overlaps rule 1 for NUT-M8 (2026-04-01 to 2026-04-30)\n"))
        self.assertEqual(self.stock("reorder", "add", "NUT-M8", "--from", "2026-05-01", "--until", "2026-05-31",
                                    "--point", "1", "--qty", "1").code, 0)
