from __future__ import annotations

from decimal import Decimal

from stockroom.errors import InsufficientStock, NotFound, ValidationError
from stockroom.model import Location
from stockroom.repo import items as item_repo
from stockroom.repo import movements as movement_repo
from stockroom.repo import stock as stock_repo
from stockroom.services import inventory
from tests.helpers import StockroomTest

A01 = Location("MAIN", "A-01")
A02 = Location("MAIN", "A-02")
B01 = Location("MAIN", "B-01")
R01 = Location("EAST", "R-01")


class ReceiveTest(StockroomTest):
    def test_adds_to_the_bin(self):
        inventory.receive(self.conn, "NUT-M8", 50, A01)
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", A01), 200)

    def test_into_an_empty_bin(self):
        inventory.receive(self.conn, "NUT-M8", 50, "east/r-02")
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", Location("EAST", "R-02")), 50)

    def test_records_a_movement(self):
        movement = inventory.receive(self.conn, "NUT-M8", "50", A01, unit_cost="0.05", reference=" PO  12 ")
        self.assertEqual((movement.kind, movement.qty, movement.target, movement.source, movement.reference),
                         ("receive", 50, A01, None, "PO 12"))
        self.assertEqual(movement.at, "2026-03-14T12:00:00Z")
        self.assertEqual(movement_repo.last(self.conn, "NUT-M8").id, movement.id)

    def test_price_moves_the_average_cost(self):
        inventory.receive(self.conn, "NUT-M8", 50, A01, unit_cost="0.08")
        # (150 x 0.04 + 50 x 0.08) / 200 = 0.05
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").unit_cost, Decimal("0.0500"))

    def test_without_a_price_the_cost_stays(self):
        inventory.receive(self.conn, "NUT-M8", 50, A01)
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").unit_cost, Decimal("0.0400"))

    def test_unknown_item_or_bin(self):
        with self.assertRaises(NotFound):
            inventory.receive(self.conn, "NOPE", 1, A01)
        with self.assertRaises(NotFound):
            inventory.receive(self.conn, "NUT-M8", 1, "MAIN/Z-99")
        with self.assertRaises(NotFound):
            inventory.receive(self.conn, "NUT-M8", 1, "WEST/A-01")

    def test_quantity_must_be_positive(self):
        for qty in (0, -3, "x", "1.5", True):
            with self.assertRaises(ValidationError, msg=repr(qty)):
                inventory.receive(self.conn, "NUT-M8", qty, A01)


class ShipTest(StockroomTest):
    def test_takes_from_the_bin(self):
        inventory.ship(self.conn, "BOLT-M8", 100, A01)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 400)
        self.assertEqual(stock_repo.on_hand(self.conn, "BOLT-M8"), 520)

    def test_emptying_a_bin_removes_its_level(self):
        inventory.ship(self.conn, "HELMET", 6, B01)
        self.assertEqual(stock_repo.levels(self.conn, sku="HELMET"), [])

    def test_not_enough(self):
        with self.assertRaises(InsufficientStock) as caught:
            inventory.ship(self.conn, "HELMET", 7, B01)
        self.assertEqual((caught.exception.on_hand, caught.exception.requested), (6, 7))
        self.assertEqual(stock_repo.level(self.conn, "HELMET", B01), 6)

    def test_other_bins_do_not_count(self):
        with self.assertRaises(InsufficientStock):
            inventory.ship(self.conn, "BOLT-M8", 121, R01)

    def test_the_cost_stays(self):
        inventory.ship(self.conn, "HELMET", 2, B01)
        self.assertEqual(item_repo.get(self.conn, "HELMET").unit_cost, Decimal("12.4000"))


class MoveTest(StockroomTest):
    def test_between_bins_of_one_warehouse(self):
        movement = inventory.move(self.conn, "BOLT-M8", 200, A01, A02)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 300)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A02), 200)
        self.assertEqual(stock_repo.on_hand(self.conn, "BOLT-M8", "MAIN"), 500)
        self.assertEqual((movement.source, movement.target, movement.delta), (A01, A02, 0))

    def test_between_warehouses(self):
        inventory.move(self.conn, "BOLT-M8", 120, R01, A01)
        self.assertEqual(stock_repo.on_hand(self.conn, "BOLT-M8", "EAST"), 0)
        self.assertEqual(stock_repo.on_hand(self.conn, "BOLT-M8", "MAIN"), 620)

    def test_one_movement_per_move(self):
        before = len(movement_repo.search(self.conn))
        inventory.move(self.conn, "BOLT-M8", 10, A01, B01)
        self.assertEqual(len(movement_repo.search(self.conn)), before + 1)

    def test_not_enough_in_the_source(self):
        with self.assertRaises(InsufficientStock):
            inventory.move(self.conn, "HELMET", 7, B01, A01)
        self.assertEqual(stock_repo.level(self.conn, "HELMET", A01), 0)

    def test_same_bin(self):
        with self.assertRaises(ValidationError):
            inventory.move(self.conn, "HELMET", 1, B01, "main/b-01")


class AdjustAndCountTest(StockroomTest):
    def test_adjust_down(self):
        movement = inventory.adjust(self.conn, "TAPE-PVC", A02, 15, reason="water damage")
        self.assertEqual((movement.kind, movement.qty, movement.source, movement.target, movement.note),
                         ("adjust", 3, A02, None, "water damage"))
        self.assertEqual(movement.delta, -3)

    def test_adjust_up_into_an_empty_bin(self):
        movement = inventory.adjust(self.conn, "TAPE-PVC", A01, 4, reason="found a box")
        self.assertEqual((movement.qty, movement.target, movement.delta), (4, A01, 4))
        self.assertEqual(stock_repo.on_hand(self.conn, "TAPE-PVC"), 22)

    def test_adjust_to_the_same_level_writes_nothing(self):
        before = len(movement_repo.search(self.conn))
        self.assertIsNone(inventory.adjust(self.conn, "TAPE-PVC", A02, 18, reason="checked"))
        self.assertEqual(len(movement_repo.search(self.conn)), before)

    def test_adjust_needs_a_reason(self):
        with self.assertRaises(ValidationError):
            inventory.adjust(self.conn, "TAPE-PVC", A02, 15, reason="")

    def test_count_books_the_variance(self):
        result = inventory.count(self.conn, "GLOVE-L", R01, 43)
        self.assertEqual((result.expected, result.counted, result.variance), (40, 43, 3))
        self.assertEqual(stock_repo.level(self.conn, "GLOVE-L", R01), 43)
        last = movement_repo.last(self.conn, "GLOVE-L")
        self.assertEqual((last.kind, last.qty, last.note), ("count", 3, "counted 43, expected 40"))

    def test_count_without_variance_is_still_recorded(self):
        inventory.count(self.conn, "GLOVE-L", R01, 40)
        self.assertEqual(movement_repo.last(self.conn, "GLOVE-L").kind, "count")

    def test_failed_change_leaves_nothing_behind(self):
        before = (stock_repo.levels(self.conn), len(movement_repo.search(self.conn)))
        with self.assertRaises(InsufficientStock):
            inventory.move(self.conn, "WASHER-M8", 901, A02, A01)
        self.assertEqual((stock_repo.levels(self.conn), len(movement_repo.search(self.conn))), before)
