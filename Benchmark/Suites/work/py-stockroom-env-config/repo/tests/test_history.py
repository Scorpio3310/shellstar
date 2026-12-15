from __future__ import annotations

import json
from datetime import datetime, timezone

from stockroom.model import Location, Movement
from stockroom.reports import history
from stockroom.services import catalog, inventory, lots
from stockroom.util import clock
from tests.helpers import StockroomTest


class HistoryTest(StockroomTest):
    def setUp(self):
        super().setUp()
        with clock.frozen(datetime(2026, 3, 15, 8, 5, tzinfo=timezone.utc)):
            inventory.ship(self.conn, "BOLT-M8", 40, "MAIN/A-01", reference="SO-1001")
            inventory.move(self.conn, "BOLT-M8", 60, "MAIN/A-01", "EAST/R-01", note="for the east crew")
        with clock.frozen(datetime(2026, 3, 16, 17, 45, tzinfo=timezone.utc)):
            inventory.count(self.conn, "BOLT-M8", "EAST/R-01", 178)
            inventory.adjust(self.conn, "BOLT-M8", "MAIN/A-01", 395, reason="damaged box")

    def test_the_whole_history(self):
        result = self.stock("history", "bolt-m8")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "id  at                kind     change  balance  from       to         reference  note\n"
                         "--  ----------------  -------  ------  -------  ---------  ---------  ---------  "
                         "-------------------------\n"
                         " 1  2026-03-14 12:00  receive     500      500             MAIN/A-01\n"
                         " 2  2026-03-14 12:00  receive     120      620             EAST/R-01\n"
                         "10  2026-03-15 08:05  ship        -40      580  MAIN/A-01             SO-1001\n"
                         "11  2026-03-15 08:05  move          0      580  MAIN/A-01  EAST/R-01             "
                         "for the east crew\n"
                         "12  2026-03-16 17:45  count        -2      578  EAST/R-01                        "
                         "counted 178, expected 180\n"
                         "13  2026-03-16 17:45  adjust       -5      573  MAIN/A-01                        "
                         "damaged box\n"
                         "on hand: 573 ea\n")

    def test_one_warehouse(self):
        self.assertEqual(self.stock("history", "BOLT-M8", "--warehouse", "east").out.splitlines()[2:], [
            " 2  2026-03-14 12:00  receive     120      120             EAST/R-01",
            "11  2026-03-15 08:05  move         60      180  MAIN/A-01  EAST/R-01             for the east crew",
            "12  2026-03-16 17:45  count        -2      178  EAST/R-01                        counted 178, expected 180",
            "on hand in EAST: 178 ea",
        ])

    def test_one_bin(self):
        self.assertEqual(self.stock("history", "BOLT-M8", "--bin", "main/a-01", "--format", "csv").out,
                         "id,at,kind,change,balance,from,to,reference,note\r\n"
                         "1,2026-03-14 12:00,receive,500,500,,MAIN/A-01,,\r\n"
                         "10,2026-03-15 08:05,ship,-40,460,MAIN/A-01,,SO-1001,\r\n"
                         "11,2026-03-15 08:05,move,-60,400,MAIN/A-01,EAST/R-01,,for the east crew\r\n"
                         "13,2026-03-16 17:45,adjust,-5,395,MAIN/A-01,,,damaged box\r\n")

    def test_later_rows_keep_the_running_balance(self):
        lines = self.stock("history", "BOLT-M8", "--since", "2026-03-16").out.splitlines()
        self.assertEqual([line.split()[0] for line in lines[2:-1]], ["12", "13"])
        self.assertEqual(lines[-1], "on hand: 573 ea")
        found = json.loads(self.stock("history", "BOLT-M8", "--last", "1", "--format", "json").out)
        self.assertEqual(found, [{"id": 13, "at": "2026-03-16T17:45:00Z", "kind": "adjust", "change": -5,
                                  "balance": 573, "from": "MAIN/A-01", "to": None, "reference": None,
                                  "note": "damaged box"}])

    def test_an_item_with_no_movements(self):
        catalog.add_item(self.conn, "BRUSH", "Paint brush 50mm", "consumables")
        self.assertEqual(self.stock("history", "BRUSH").out,
                         "id  at  kind  change  balance  from  to  reference  note\n"
                         "--  --  ----  ------  -------  ----  --  ---------  ----\n"
                         "on hand: 0 ea\n")

    def test_bad_arguments(self):
        cases = [
            (("history", "NOPE"), "stock: no such item: NOPE\n"),
            (("history", "BOLT-M8", "--bin", "EAST/R-09"), "stock: no such bin: EAST/R-09\n"),
            (("history", "BOLT-M8", "--warehouse", "WEST"), "stock: no such warehouse: WEST\n"),
            (("history", "BOLT-M8", "--warehouse", "EAST", "--bin", "EAST/R-01"),
             "stock: give --warehouse or --bin, not both\n"),
            (("history", "BOLT-M8", "--since", "last week"), "stock: since: not a date (YYYY-MM-DD): 'last week'\n"),
        ]
        for argv, message in cases:
            result = self.stock(*argv)
            self.assertEqual((result.code, result.err), (2, message), argv)


class LotHistoryTest(StockroomTest):
    def test_lots_get_a_column(self):
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables", unit_cost="4.20")
        lots.track(self.conn, "SEAL-W")
        inventory.receive(self.conn, "SEAL-W", 24, "MAIN/A-02", lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 36, "MAIN/A-02", lot="2409", expires="2026-09-30")
        lots.ship(self.conn, "SEAL-W", 30, "MAIN/A-02", reference="SO-2210")
        self.assertEqual(self.stock("history", "SEAL-W").out,
                         "id  at                kind     change  balance  lot   from       to         reference  note\n"
                         "--  ----------------  -------  ------  -------  ----  ---------  ---------  ---------  ----\n"
                         "10  2026-03-14 12:00  receive      24       24  2403             MAIN/A-02\n"
                         "11  2026-03-14 12:00  receive      36       60  2409             MAIN/A-02\n"
                         "12  2026-03-14 12:00  ship        -24       36  2403  MAIN/A-02             SO-2210\n"
                         "13  2026-03-14 12:00  ship         -6       30  2409  MAIN/A-02             SO-2210\n"
                         "on hand: 30 ea\n")


class ScopeTest(StockroomTest):
    seeded = False

    def test_changes_by_scope(self):
        a01, a02, r01 = Location("MAIN", "A-01"), Location("MAIN", "A-02"), Location("EAST", "R-01")
        inside = Movement("move", "X", 5, source=a01, target=a02)
        across = Movement("move", "X", 5, source=a01, target=r01)
        everywhere, main, bin_a01 = history.Scope(), history.Scope(warehouse="MAIN"), history.Scope(location=a01)
        self.assertEqual([scope.change(inside) for scope in (everywhere, main, bin_a01)], [0, 0, -5])
        self.assertEqual([scope.change(across) for scope in (everywhere, main, bin_a01)], [0, -5, -5])
        self.assertTrue(history.Scope(warehouse="EAST").touches(across))
        self.assertFalse(history.Scope(warehouse="EAST").touches(inside))
