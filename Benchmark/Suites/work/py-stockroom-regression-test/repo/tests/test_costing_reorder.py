from __future__ import annotations

import unittest
from decimal import Decimal

from stockroom.model import Item
from stockroom.services import costing, inventory, reorder
from tests.helpers import StockroomTest


class AverageCostTest(unittest.TestCase):
    def test_weighted_by_quantity(self):
        self.assertEqual(costing.average(100, Decimal("1.00"), 300, Decimal("2.00")), Decimal("1.7500"))

    def test_nothing_on_hand_takes_the_price(self):
        self.assertEqual(costing.average(0, Decimal("9.99"), 10, Decimal("1.234567")), Decimal("1.2346"))
        self.assertEqual(costing.average(-4, Decimal("9.99"), 10, Decimal("2")), Decimal("2.0000"))

    def test_rounds_half_up_to_four_places(self):
        # (1 x 0.0001 + 1 x 0.0002) / 2 = 0.00015
        self.assertEqual(costing.average(1, Decimal("0.0001"), 1, Decimal("0.0002")), Decimal("0.0002"))

    def test_received_must_be_positive(self):
        with self.assertRaises(ValueError):
            costing.average(1, Decimal("1"), 0, Decimal("1"))

    def test_value_in_cents(self):
        self.assertEqual(costing.value(3, Decimal("0.3333")), Decimal("1.00"))
        self.assertEqual(costing.value(1, Decimal("0.005")), Decimal("0.01"))


class ReorderRulesTest(unittest.TestCase):
    def item(self, point, qty, active=True):
        return Item(sku="A-1", name="A", category="misc", reorder_point=point, reorder_qty=qty, active=active)

    def test_needs_order_at_the_point(self):
        self.assertTrue(reorder.needs_order(self.item(10, 5), 10))
        self.assertFalse(reorder.needs_order(self.item(10, 5), 11))

    def test_zero_point_is_never_ordered(self):
        self.assertFalse(reorder.needs_order(self.item(0, 5), 0))

    def test_retired_items_are_never_ordered(self):
        self.assertFalse(reorder.needs_order(self.item(10, 5, active=False), 0))

    def test_suggest_tops_up(self):
        self.assertEqual(reorder.suggest_qty(self.item(10, 50), 4, 1), 56)

    def test_suggest_rounds_up_to_packs(self):
        self.assertEqual(reorder.suggest_qty(self.item(10, 50), 4, 12), 60)
        self.assertEqual(reorder.round_up(48, 12), 48)

    def test_suggest_at_least_one(self):
        self.assertEqual(reorder.suggest_qty(self.item(10, 0), 10, 1), 1)


class SuggestionsTest(StockroomTest):
    def test_order_and_lead_time(self):
        found = reorder.suggestions(self.conn, self.config())
        self.assertEqual([(s.item.sku, s.shortfall, s.suggest, s.lead_days) for s in found],
                         [("NUT-M8", 50, 1050, 7), ("TAPE-PVC", 2, 42, 9)])

    def test_settings(self):
        config = self.config(**{"reorder.default_lead_days": "3", "reorder.safety_days": "0"})
        self.assertEqual([s.lead_days for s in reorder.suggestions(self.conn, config)], [5, 3])

    def test_shipping_makes_an_item_low(self):
        inventory.ship(self.conn, "GLOVE-L", 35, "EAST/R-01")
        found = {s.item.sku: s for s in reorder.suggestions(self.conn, self.config())}
        self.assertEqual((found["GLOVE-L"].on_hand, found["GLOVE-L"].suggest), (5, 55))
