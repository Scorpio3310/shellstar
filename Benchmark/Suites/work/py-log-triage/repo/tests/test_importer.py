import unittest
from datetime import datetime

from importer.parse import parse_record, parse_timestamp
from importer.run import import_lines, summary


class ImporterTest(unittest.TestCase):
    def test_timestamp(self):
        self.assertEqual(parse_timestamp("2026-03-13T21:04:11"), datetime(2026, 3, 13, 21, 4, 11))

    def test_record(self):
        record = parse_record('{"id": 7, "source": "core-db", "ts": "2026-03-13T21:04:11", "kind": "sale", "amount": 1999}')
        self.assertEqual(record.id, 7)
        self.assertEqual(record.when, datetime(2026, 3, 13, 21, 4, 11))

    def test_import_skips_blank_lines_and_comments(self):
        lines = ["# export of 2026-03-13", "",
                 '{"id": 1, "source": "core-db", "ts": "2026-03-13T00:00:01", "kind": "sale", "amount": 500}',
                 '{"id": 2, "source": "core-db", "ts": "2026-03-13T00:00:02", "kind": "refund", "amount": 200}']
        records = import_lines(lines)
        self.assertEqual([record.id for record in records], [1, 2])
        self.assertEqual(summary(records), [("refund", 200), ("sale", 500)])


if __name__ == "__main__":
    unittest.main()
