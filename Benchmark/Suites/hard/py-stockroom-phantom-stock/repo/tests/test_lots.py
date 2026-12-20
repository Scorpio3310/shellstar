from __future__ import annotations

from datetime import datetime, timezone

from stockroom import importer
from stockroom.errors import ImportFailed, InsufficientStock, NotFound, ValidationError
from stockroom.model import Location, Lot
from stockroom.repo import items as item_repo
from stockroom.repo import lots as lot_repo
from stockroom.repo import movements as movement_repo
from stockroom.repo import stock as stock_repo
from stockroom.services import audit, catalog, inventory, lots, purchasing
from stockroom.util import clock, text
from tests.helpers import StockroomTest, fixture

A01 = Location("MAIN", "A-01")
A02 = Location("MAIN", "A-02")
B01 = Location("MAIN", "B-01")
R02 = Location("EAST", "R-02")


class LotCase(StockroomTest):
    """The standard stockroom plus SEAL-W, a sealant that tracks lots (the clock reads 2026-03-14)."""

    def setUp(self):
        super().setUp()
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables", supplier="NORD",
                         unit_cost="4.20", reorder_point=24, reorder_qty=48)
        lots.track(self.conn, "SEAL-W")

    def lot_levels(self, location=A02):
        return [(level.lot.code, level.qty) for level in lot_repo.in_bin(self.conn, "SEAL-W", location)]

    def stock_three_lots(self):
        inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 12, A02, lot="2401", expires="2026-03-10")
        inventory.receive(self.conn, "SEAL-W", 36, A02, lot="2409", expires="2026-09-30")


class ReceiveLotTest(LotCase):
    def test_a_receipt_books_its_lot(self):
        movement = inventory.receive(self.conn, "seal-w", 24, A02, lot=" 2403 ", expires="2026-03-31")
        self.assertEqual((movement.lot, movement.qty, movement.target), ("2403", 24, A02))
        self.assertEqual(movement_repo.last(self.conn, "SEAL-W").lot, "2403")
        self.assertEqual(lot_repo.get(self.conn, "SEAL-W", "2403"), Lot("SEAL-W", "2403", "2026-03-31", "2026-03-14"))
        self.assertEqual(self.lot_levels(), [("2403", 24)])
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 24)

    def test_a_lot_keeps_the_date_it_arrived_with(self):
        inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 6, B01, lot="2403")
        inventory.receive(self.conn, "SEAL-W", 6, B01, lot="2403", expires="2026-03-31")
        with self.assertRaises(ValidationError) as caught:
            inventory.receive(self.conn, "SEAL-W", 6, B01, lot="2403", expires="2026-04-30")
        self.assertEqual(str(caught.exception), "expires: lot 2403 of SEAL-W expires 2026-03-31, not 2026-04-30")
        self.assertEqual(self.lot_levels(B01), [("2403", 12)])

    def test_a_lot_may_have_no_date(self):
        inventory.receive(self.conn, "SEAL-W", 10, A02, lot="TRACE-1")
        self.assertIsNone(lot_repo.get(self.conn, "SEAL-W", "TRACE-1").expires_on)
        with self.assertRaises(ValidationError) as caught:
            inventory.receive(self.conn, "SEAL-W", 1, A02, lot="TRACE-1", expires="2027-01-01")
        self.assertEqual(str(caught.exception), "expires: lot TRACE-1 of SEAL-W expires never, not 2027-01-01")

    def test_an_item_that_tracks_lots_needs_one(self):
        cases = [
            lambda: inventory.receive(self.conn, "SEAL-W", 1, A02),
            lambda: inventory.ship(self.conn, "SEAL-W", 1, A02),
            lambda: inventory.move(self.conn, "SEAL-W", 1, A02, B01),
            lambda: inventory.adjust(self.conn, "SEAL-W", A02, 3, reason="found"),
            lambda: inventory.count(self.conn, "SEAL-W", A02, 3),
        ]
        for change in cases:
            with self.assertRaises(ValidationError) as caught:
                change()
            self.assertEqual(str(caught.exception), "lot: SEAL-W is tracked by lot: say which lot")
        self.assertEqual(movement_repo.search(self.conn, sku="SEAL-W"), [])

    def test_other_items_take_no_lot(self):
        with self.assertRaises(ValidationError) as caught:
            inventory.receive(self.conn, "NUT-M8", 1, A01, lot="L1")
        self.assertEqual(str(caught.exception), "lot: NUT-M8 does not track lots")
        with self.assertRaises(ValidationError) as caught:
            inventory.receive(self.conn, "NUT-M8", 1, A01, expires="2027-01-01")
        self.assertEqual(str(caught.exception), "expires: NUT-M8 does not track lots")
        with self.assertRaises(ValidationError):
            inventory.ship(self.conn, "NUT-M8", 1, A01, lot="L1")

    def test_lot_numbers(self):
        self.assertEqual(text.lot(" b24-07.a "), "B24-07.A")
        for bad in ("", "24 07", "-24", "x" * 25, "24/07"):
            with self.assertRaises(ValidationError, msg=bad):
                text.lot(bad)

    def test_a_bad_date_changes_nothing(self):
        with self.assertRaises(ValidationError) as caught:
            inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="31.3.2026")
        self.assertEqual(str(caught.exception), "expires: not a date (YYYY-MM-DD): '31.3.2026'")
        self.assertIsNone(lot_repo.find(self.conn, "SEAL-W", "2403"))
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 0)


class PickTest(LotCase):
    def test_first_expiry_first_out(self):
        self.stock_three_lots()
        inventory.receive(self.conn, "SEAL-W", 5, A02, lot="TRACE-1")
        self.assertEqual(lots.pick(self.conn, "SEAL-W", 40, A02), [("2403", 24), ("2409", 16)])
        self.assertEqual(lots.pick(self.conn, "SEAL-W", 70, A02, expired=True),
                         [("2401", 12), ("2403", 24), ("2409", 34)])
        self.assertEqual(lots.pick(self.conn, "SEAL-W", 65, A02), [("2403", 24), ("2409", 36), ("TRACE-1", 5)])

    def test_the_same_date_goes_by_arrival(self):
        with clock.frozen(datetime(2026, 3, 1, 9, 0, tzinfo=timezone.utc)):
            inventory.receive(self.conn, "SEAL-W", 10, A02, lot="B", expires="2026-06-30")
        inventory.receive(self.conn, "SEAL-W", 10, A02, lot="A", expires="2026-06-30")
        self.assertEqual(lots.pick(self.conn, "SEAL-W", 15, A02), [("B", 10), ("A", 5)])

    def test_not_enough_in_date(self):
        self.stock_three_lots()
        with self.assertRaises(InsufficientStock) as caught:
            lots.pick(self.conn, "SEAL-W", 61, A02)
        self.assertEqual(str(caught.exception),
                         "not enough SEAL-W in MAIN/A-02 (12 past their date): 60 on hand, 61 requested")
        with self.assertRaises(InsufficientStock) as caught:
            lots.pick(self.conn, "SEAL-W", 1, B01)
        self.assertEqual(str(caught.exception), "not enough SEAL-W in MAIN/B-01: 0 on hand, 1 requested")


class ShipLotTest(LotCase):
    def setUp(self):
        super().setUp()
        self.stock_three_lots()

    def test_one_movement_per_lot(self):
        done = lots.ship(self.conn, "SEAL-W", 30, "MAIN/A-02", reference="SO-2210")
        self.assertEqual([(m.kind, m.lot, m.qty, m.source, m.reference) for m in done],
                         [("ship", "2403", 24, A02, "SO-2210"), ("ship", "2409", 6, A02, "SO-2210")])
        self.assertEqual(self.lot_levels(), [("2401", 12), ("2409", 30)])
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 42)

    def test_a_named_lot(self):
        done = lots.ship(self.conn, "SEAL-W", 5, A02, lot="2401", note="returned to supplier")
        self.assertEqual([(m.lot, m.qty) for m in done], [("2401", 5)])
        with self.assertRaises(InsufficientStock) as caught:
            lots.ship(self.conn, "SEAL-W", 8, A02, lot="2401")
        self.assertEqual(str(caught.exception), "not enough SEAL-W in MAIN/A-02 lot 2401: 7 on hand, 8 requested")
        with self.assertRaises(NotFound) as caught:
            lots.ship(self.conn, "SEAL-W", 1, A02, lot="9999")
        self.assertEqual(str(caught.exception), "no such lot: SEAL-W 9999")

    def test_lots_never_go_below_zero(self):
        with self.assertRaises(InsufficientStock):
            lots.ship(self.conn, "SEAL-W", 61, A02, allow_negative=True)
        with self.assertRaises(InsufficientStock):
            inventory.ship(self.conn, "SEAL-W", 13, A02, lot="2401", allow_negative=True)
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 72)

    def test_a_failed_pick_ships_nothing(self):
        with self.assertRaises(InsufficientStock):
            lots.ship(self.conn, "SEAL-W", 70, A02)
        self.assertEqual(self.lot_levels(), [("2401", 12), ("2403", 24), ("2409", 36)])
        self.assertEqual(len(movement_repo.search(self.conn, sku="SEAL-W")), 3)

    def test_other_items_ship_as_before(self):
        done = lots.ship(self.conn, "BOLT-M8", 20, A01, reference="SO-2211")
        self.assertEqual([(m.sku, m.qty, m.lot) for m in done], [("BOLT-M8", 20, None)])
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 480)

    def test_moves_carry_their_lots(self):
        done = lots.move(self.conn, "SEAL-W", 20, A02, "main/b-01", note="quarantine")
        self.assertEqual([(m.kind, m.lot, m.qty, m.target) for m in done],
                         [("move", "2401", 12, B01), ("move", "2403", 8, B01)])
        self.assertEqual(self.lot_levels(B01), [("2401", 12), ("2403", 8)])
        self.assertEqual(self.lot_levels(), [("2403", 16), ("2409", 36)])
        self.assertEqual((stock_repo.level(self.conn, "SEAL-W", A02), stock_repo.level(self.conn, "SEAL-W", B01)),
                         (52, 20))

    def test_a_move_needs_two_bins(self):
        with self.assertRaises(ValidationError) as caught:
            lots.move(self.conn, "SEAL-W", 1, A02, "MAIN/A-02")
        self.assertEqual(str(caught.exception), "to: the bins must differ: MAIN/A-02")
        with self.assertRaises(NotFound):
            lots.move(self.conn, "SEAL-W", 1, A02, "MAIN/Z-9")

    def test_adjusting_one_lot(self):
        movement = inventory.adjust(self.conn, "SEAL-W", A02, 0, reason="expired, binned", lot="2401")
        self.assertEqual((movement.lot, movement.qty, movement.source), ("2401", 12, A02))
        self.assertIsNone(inventory.adjust(self.conn, "SEAL-W", A02, 0, reason="again", lot="2401"))
        self.assertEqual(self.lot_levels(), [("2403", 24), ("2409", 36)])
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 60)

    def test_counting_one_lot(self):
        result = inventory.count(self.conn, "SEAL-W", A02, 33, lot="2409")
        self.assertEqual((result.lot, result.expected, result.counted, result.variance), ("2409", 36, 33, -3))
        self.assertEqual(movement_repo.last(self.conn, "SEAL-W").note, "counted 33, expected 36")
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 69)
        result = inventory.count(self.conn, "SEAL-W", B01, 4, lot="2409")
        self.assertEqual((result.expected, result.variance), (0, 4))
        self.assertEqual(self.lot_levels(B01), [("2409", 4)])

    def test_days_left(self):
        self.assertEqual([lots.days_left(lot) for lot in lot_repo.of_item(self.conn, "SEAL-W")], [-4, 17, 200])
        self.assertIsNone(lots.days_left(Lot("SEAL-W", "X")))
        self.assertTrue(Lot("SEAL-W", "X", "2026-03-13").expired("2026-03-14"))
        self.assertFalse(Lot("SEAL-W", "X", "2026-03-14").expired("2026-03-14"))


class TrackingTest(LotCase):
    def test_stock_on_hand_goes_into_one_lot(self):
        item = lots.track(self.conn, "bolt-m8", lot="opening", expires="2030-12-31")
        self.assertTrue(item.lot_tracked)
        self.assertTrue(item_repo.get(self.conn, "BOLT-M8").lot_tracked)
        found = [(level.lot.code, str(level.location), level.qty) for level in lot_repo.levels(self.conn, sku="BOLT-M8")]
        self.assertEqual(found, [("OPENING", "EAST/R-01", 120), ("OPENING", "MAIN/A-01", 500)])
        self.assertEqual(lot_repo.get(self.conn, "BOLT-M8", "OPENING").expires_on, "2030-12-31")
        self.assertEqual(audit.check(self.conn, self.config()), [])

    def test_stock_on_hand_needs_a_lot(self):
        with self.assertRaises(ValidationError) as caught:
            lots.track(self.conn, "BOLT-M8")
        self.assertEqual(str(caught.exception), "lot: BOLT-M8 holds 620; say which lot that stock is (--lot)")
        with self.assertRaises(ValidationError) as caught:
            lots.track(self.conn, "SEAL-W")
        self.assertEqual(str(caught.exception), "SEAL-W already tracks lots")
        catalog.add_item(self.conn, "SEAL-C", "Silicone sealant clear 310ml", "consumables")
        with self.assertRaises(ValidationError) as caught:
            lots.track(self.conn, "SEAL-C", lot="2403")
        self.assertEqual(str(caught.exception), "lot: SEAL-C holds no stock to put in lot 2403")
        self.assertFalse(item_repo.get(self.conn, "SEAL-C").lot_tracked)

    def test_a_negative_level_is_counted_first(self):
        inventory.ship(self.conn, "NUT-M8", 160, A01, allow_negative=True)
        with self.assertRaises(ValidationError) as caught:
            lots.track(self.conn, "NUT-M8", lot="OPENING")
        self.assertEqual(str(caught.exception), "NUT-M8 is -10 in MAIN/A-01; count it before tracking lots")

    def test_untracking_keeps_levels_and_history(self):
        self.stock_three_lots()
        item = lots.untrack(self.conn, "SEAL-W")
        self.assertFalse(item.lot_tracked)
        self.assertEqual(lot_repo.levels(self.conn, sku="SEAL-W"), [])
        self.assertEqual(stock_repo.level(self.conn, "SEAL-W", A02), 72)
        self.assertEqual([m.lot for m in movement_repo.search(self.conn, sku="SEAL-W")], ["2403", "2401", "2409"])
        inventory.ship(self.conn, "SEAL-W", 70, A02)
        with self.assertRaises(ValidationError) as caught:
            lots.untrack(self.conn, "SEAL-W")
        self.assertEqual(str(caught.exception), "SEAL-W does not track lots")
        self.assertEqual(audit.check(self.conn, self.config()), [])

    def test_item_edits_keep_tracking(self):
        catalog.edit_item(self.conn, "SEAL-W", {"unit_cost": "4.35"})
        self.assertTrue(item_repo.get(self.conn, "SEAL-W").lot_tracked)


class LotCheckTest(LotCase):
    def test_lots_that_do_not_add_up(self):
        self.stock_three_lots()
        self.conn.execute("UPDATE lot_stock SET qty = 20 WHERE lot = '2403'")
        self.conn.execute("DELETE FROM lot_stock WHERE lot = '2409'")
        self.assertEqual([str(problem) for problem in audit.check(self.conn, self.config())],
                         ["lots: SEAL-W in MAIN/A-02 holds 72, its lots add up to 32"])

    def test_lots_of_stock_that_is_gone(self):
        inventory.receive(self.conn, "SEAL-W", 5, A02, lot="2403")
        self.conn.execute("DELETE FROM stock WHERE sku = 'SEAL-W'")
        self.assertEqual([str(problem) for problem in audit.check(self.conn, self.config())],
                         ["ledger: SEAL-W in MAIN/A-02 holds 0, the movements add up to 5",
                          "lots: SEAL-W in MAIN/A-02 holds 0, its lots add up to 5"])


class LotImportTest(LotCase):
    def test_delivery_notes_with_lots(self):
        self.assertEqual(importer.import_stock(self.conn, fixture("stock-lots.csv"), self.config()), 4)
        self.assertEqual(self.lot_levels(), [("2403", 24), ("2409", 36)])
        self.assertEqual(self.lot_levels(R02), [("2409", 12)])
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", A01), 250)

    def test_rows_without_a_lot(self):
        path = self.write("delivery.csv", "sku,location,qty,lot,expires\n"
                                          "SEAL-W,MAIN/A-02,24,2403,2026-03-31\n"
                                          "SEAL-W,MAIN/A-02,12,,\n"
                                          "NUT-M8,MAIN/A-01,100,N-1,\n")
        with self.assertRaises(ImportFailed) as caught:
            importer.import_stock(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(), ["delivery.csv:3: lot: SEAL-W is tracked by lot: say which lot",
                                                    "delivery.csv:4: lot: NUT-M8 does not track lots"])
        self.assertIsNone(lot_repo.find(self.conn, "SEAL-W", "2403"))


class LotDeliveryTest(LotCase):
    def setUp(self):
        super().setUp()
        order = purchasing.create(self.conn, "NORD")
        purchasing.add_line(self.conn, order.number, "SEAL-W", 48)
        purchasing.add_line(self.conn, order.number, "TAPE-PVC", 40)
        self.number = purchasing.send(self.conn, order.number, self.config()).number

    def test_a_delivery_names_the_lot(self):
        order = purchasing.receive(self.conn, self.number, A02, lots={"seal-w": "2411"},
                                   expires={"SEAL-W": "2026-11-30"})
        self.assertEqual(order.status, "received")
        self.assertEqual(self.lot_levels(), [("2411", 48)])
        self.assertEqual(lot_repo.get(self.conn, "SEAL-W", "2411").expires_on, "2026-11-30")
        self.assertEqual([(m.sku, m.lot, m.reference) for m in movement_repo.search(self.conn)[-2:]],
                         [("SEAL-W", "2411", self.number), ("TAPE-PVC", None, self.number)])

    def test_without_the_lot_nothing_is_received(self):
        with self.assertRaises(ValidationError) as caught:
            purchasing.receive(self.conn, self.number, A02)
        self.assertEqual(str(caught.exception), "lot: SEAL-W is tracked by lot: say which lot")
        self.assertEqual(stock_repo.level(self.conn, "TAPE-PVC", A02), 18)

    def test_a_lot_for_a_line_not_delivered(self):
        with self.assertRaises(ValidationError) as caught:
            purchasing.receive(self.conn, self.number, A02, {"TAPE-PVC": 40}, lots={"SEAL-W": "2411"})
        self.assertEqual(str(caught.exception), "lot: SEAL-W: a lot or expiry date for a line not delivered")
