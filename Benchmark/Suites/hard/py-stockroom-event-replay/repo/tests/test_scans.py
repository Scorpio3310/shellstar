from __future__ import annotations

import json

from stockroom.errors import ImportFailed
from stockroom.importer import import_scans
from stockroom.model import Location
from stockroom.repo import movements as movement_repo
from stockroom.repo import stock as stock_repo
from tests.helpers import StockroomTest


def scans(*records: dict) -> str:
    return "".join(json.dumps(record) + "\n" for record in records)


SHIFT = scans(
    {"device": "H1", "seq": 11, "at": "2026-03-14T13:05:00+01:00", "op": "receive", "sku": "NUT-M8", "qty": 100,
     "to": "MAIN/B-01"},
    {"device": "H1", "seq": 12, "at": "2026-03-14T13:20:41+01:00", "op": "move", "sku": "NUT-M8", "qty": 40,
     "from": "MAIN/B-01", "to": "MAIN/A-02"},
    {"device": "H1", "seq": 13, "at": "2026-03-14T14:02:09+01:00", "op": "ship", "sku": "BOLT-M8", "qty": 30,
     "from": "MAIN/A-01"},
    {"device": "H1", "seq": 14, "at": "2026-03-14T14:30:00+01:00", "op": "count", "sku": "TAPE-PVC", "qty": 17,
     "bin": "MAIN/A-02"},
)


class ScanImportTest(StockroomTest):
    def level(self, sku: str, where: str) -> int:
        return stock_repo.level(self.conn, sku, Location.parse(where))

    def test_one_handhelds_shift(self):
        path = self.write("h1.jsonl", SHIFT)
        self.assertEqual(import_scans(self.conn, [path], self.config()), 4)
        self.assertEqual(self.level("NUT-M8", "MAIN/B-01"), 60)
        self.assertEqual(self.level("NUT-M8", "MAIN/A-02"), 40)
        self.assertEqual(self.level("BOLT-M8", "MAIN/A-01"), 470)
        self.assertEqual(self.level("TAPE-PVC", "MAIN/A-02"), 17)
        booked = [m for m in movement_repo.search(self.conn) if (m.reference or "").startswith("SCAN ")]
        self.assertEqual([(m.at, m.kind, m.sku, m.qty, m.reference) for m in booked], [
            ("2026-03-14T12:05:00Z", "receive", "NUT-M8", 100, "SCAN H1#11"),
            ("2026-03-14T12:20:41Z", "move", "NUT-M8", 40, "SCAN H1#12"),
            ("2026-03-14T13:02:09Z", "ship", "BOLT-M8", 30, "SCAN H1#13"),
            ("2026-03-14T13:30:00Z", "count", "TAPE-PVC", 1, "SCAN H1#14"),
        ])
        self.assertEqual(booked[-1].note, "counted 17, expected 18")

    def test_two_handhelds(self):
        first = self.write("h1.jsonl", SHIFT)
        second = self.write("h2.jsonl", scans(
            {"device": "h2", "seq": 3, "at": "2026-03-14T15:10:00+01:00", "op": "ship", "sku": "NUT-M8", "qty": 60,
             "from": "MAIN/B-01"},
            {"device": "h2", "seq": 4, "at": "2026-03-14T14:15:00Z", "op": "move", "sku": "NUT-M8", "qty": 40,
             "from": "MAIN/A-02", "to": "MAIN/A-01"},
        ))
        result = self.stock("import", "scans", first, second)
        self.assertEqual((result.code, result.out, result.err), (0, "booked 6 scans from 2 files\n", ""))
        self.assertEqual(self.level("NUT-M8", "MAIN/B-01"), 0)
        self.assertEqual(self.level("NUT-M8", "MAIN/A-01"), 190)
        self.assertEqual([m.reference for m in movement_repo.search(self.conn, sku="NUT-M8")][-2:],
                         ["SCAN H2#3", "SCAN H2#4"])

    def test_every_bad_scan_is_reported_with_its_line(self):
        path = self.write("h1.jsonl", SHIFT + "\n" + "not json\n" + scans(
            {"device": "H1", "seq": 15, "at": "2026-03-14 15:00:00", "op": "ship", "sku": "BOLT-M8", "qty": 5,
             "from": "MAIN/A-01"},
            {"device": "H1", "seq": 16, "at": "2026-03-14T15:01:00Z", "op": "pick", "sku": "BOLT-M8", "qty": 5,
             "from": "MAIN/A-01"},
            {"device": "H1", "seq": 17, "at": "2026-03-14T15:02:00Z", "op": "ship", "sku": "BOLT-M8", "qty": 0,
             "from": "MAIN/A-01"},
            {"device": "H1", "seq": 18, "at": "2026-03-14T15:03:00Z", "op": "receive", "sku": "BOLT-M8", "qty": 5,
             "to": "MAIN/Z-99"},
            {"device": "H1", "seq": 12, "at": "2026-03-14T15:04:00Z", "op": "ship", "sku": "BOLT-M8", "qty": 5,
             "from": "MAIN/A-01"},
            {"device": "H1", "seq": 19, "at": "2026-03-14T15:05:00Z", "op": "ship", "sku": "HELMET", "qty": 7,
             "from": "MAIN/B-01"},
        ))
        with self.assertRaises(ImportFailed) as caught:
            import_scans(self.conn, [path], self.config())
        self.assertEqual(caught.exception.lines(), [
            "h1.jsonl:6: not a JSON object",
            "h1.jsonl:7: at: not a time with a UTC offset: '2026-03-14 15:00:00'",
            "h1.jsonl:8: op: must be receive, ship, move or count: 'pick'",
            "h1.jsonl:9: qty: must be more than zero: 0",
            "h1.jsonl:10: no such bin: MAIN/Z-99",
            "h1.jsonl:11: seq: H1#12 appears again (first at h1.jsonl:2)",
            "h1.jsonl:12: not enough HELMET in MAIN/B-01: 6 on hand, 7 requested",
        ])
        self.assertEqual(self.level("NUT-M8", "MAIN/B-01"), 0)
        self.assertEqual(self.level("BOLT-M8", "MAIN/A-01"), 500)

    def test_the_command_lists_every_problem(self):
        path = self.write("h1.jsonl", scans(
            {"device": "H1", "seq": 1, "at": "2026-03-14T13:00:00Z", "op": "ship", "sku": "NOPE-1", "qty": 1,
             "from": "MAIN/A-01"},
            {"device": "H1", "seq": 2, "at": "2026-03-14T13:01:00Z", "op": "move", "sku": "BOLT-M8", "qty": 1,
             "from": "MAIN/A-01"},
        ))
        result = self.stock("import", "scans", path)
        self.assertEqual((result.code, result.out), (2, ""))
        self.assertEqual(result.err, "stock: h1.jsonl:1: no such item: NOPE-1\nstock: h1.jsonl:2: to: missing\n")

    def test_dry_run(self):
        path = self.write("h1.jsonl", SHIFT)
        result = self.stock("import", "scans", path, "--dry-run")
        self.assertEqual(result.out, "would book 4 scans from 1 file\n")
        self.assertEqual(self.level("NUT-M8", "MAIN/B-01"), 0)
        self.assertEqual(self.stock("check").out, "ok: the stock levels match the movements ledger\n")

    def test_an_empty_file(self):
        path = self.write("h1.jsonl", "\n")
        with self.assertRaises(ImportFailed) as caught:
            import_scans(self.conn, [path], self.config())
        self.assertEqual(caught.exception.lines(), ["h1.jsonl:1: no scans to import"])
