from __future__ import annotations

import json
from datetime import datetime, timezone

from stockroom.services import inventory
from stockroom.util import clock
from tests.helpers import StockroomTest


class MovementsReportTest(StockroomTest):
    def setUp(self):
        super().setUp()
        with clock.frozen(datetime(2026, 3, 15, 8, 5, tzinfo=timezone.utc)):
            inventory.ship(self.conn, "BOLT-M8", 40, "MAIN/A-01", reference="SO-1001")
            inventory.move(self.conn, "BOLT-M8", 60, "MAIN/A-01", "MAIN/A-02", note="closer to packing")
        with clock.frozen(datetime(2026, 3, 16, 17, 45, tzinfo=timezone.utc)):
            inventory.adjust(self.conn, "HELMET", "MAIN/B-01", 5, reason="cracked shell")
            inventory.count(self.conn, "TAPE-PVC", "MAIN/A-02", 18)

    def test_one_item(self):
        result = self.stock("movements", "--sku", "bolt-m8")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "id  at                kind     sku      qty  from       to         reference  note\n"
                         "--  ----------------  -------  -------  ---  ---------  ---------  ---------  -----------------\n"
                         " 1  2026-03-14 12:00  receive  BOLT-M8  500             MAIN/A-01\n"
                         " 2  2026-03-14 12:00  receive  BOLT-M8  120             EAST/R-01\n"
                         "10  2026-03-15 08:05  ship     BOLT-M8   40  MAIN/A-01             SO-1001\n"
                         "11  2026-03-15 08:05  move     BOLT-M8   60  MAIN/A-01  MAIN/A-02             closer to packing\n")

    def test_kinds_and_dates(self):
        result = self.stock("movements", "--kind", "adjust", "--kind", "count", "--since", "2026-03-16")
        self.assertEqual(result.out.splitlines()[2:], [
            "12  2026-03-16 17:45  adjust  HELMET      1  MAIN/B-01                        cracked shell",
            "13  2026-03-16 17:45  count   TAPE-PVC    0             MAIN/A-02             counted 18, expected 18",
        ])

    def test_until_includes_the_whole_day(self):
        result = self.stock("movements", "--until", "2026-03-15", "--format", "json")
        self.assertEqual([row["id"] for row in json.loads(result.out)], list(range(1, 12)))

    def test_warehouse(self):
        result = self.stock("movements", "--warehouse", "EAST", "--format", "json")
        self.assertEqual([row["sku"] for row in json.loads(result.out)], ["BOLT-M8", "CABLE-3G15", "GLOVE-L"])

    def test_json_keeps_timestamps(self):
        result = self.stock("movements", "--kind", "ship", "--format", "json")
        self.assertEqual(json.loads(result.out), [
            {"id": 10, "at": "2026-03-15T08:05:00Z", "kind": "ship", "sku": "BOLT-M8", "qty": 40,
             "from": "MAIN/A-01", "to": None, "reference": "SO-1001", "note": None}])

    def test_date_format_from_the_config(self):
        result = self.stock("--set", "display.date_format=%d.%m.%Y", "movements", "--kind", "ship")
        self.assertEqual(result.out.splitlines()[2],
                         "10  15.03.2026 08:05  ship  BOLT-M8   40  MAIN/A-01      SO-1001")

    def test_bad_date(self):
        result = self.stock("movements", "--since", "15/03/2026")
        self.assertEqual(result.code, 2)
        self.assertEqual(result.err, "stock: since: not a date (YYYY-MM-DD): '15/03/2026'\n")

    def test_csv(self):
        result = self.stock("movements", "--kind", "move", "--format", "csv")
        self.assertEqual(result.out,
                         "id,at,kind,sku,qty,from,to,reference,note\r\n"
                         "11,2026-03-15 08:05,move,BOLT-M8,60,MAIN/A-01,MAIN/A-02,,closer to packing\r\n")
