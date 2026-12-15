from __future__ import annotations

from decimal import Decimal

from stockroom.errors import ImportFailed
from stockroom.importer import import_items, import_stock
from stockroom.model import Location
from stockroom.repo import items as item_repo
from stockroom.repo import movements as movement_repo
from stockroom.repo import stock as stock_repo
from tests.helpers import StockroomTest, fixture


class ItemImportTest(StockroomTest):
    def test_new_items(self):
        outcome = import_items(self.conn, fixture("items-new.csv"), self.config())
        self.assertEqual(outcome.added, ["FUSE-10A", "FUSE-16A", "CLAMP-40"])
        clamp = item_repo.get(self.conn, "CLAMP-40")
        self.assertEqual((clamp.name, clamp.unit_cost, clamp.reorder_point), ("Hose clamp 40mm, stainless",
                                                                              Decimal("0.3800"), 0))

    def test_every_bad_row_is_reported_with_its_line(self):
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, fixture("items-bad.csv"), self.config())
        self.assertEqual(caught.exception.lines(), [
            "items-bad.csv:3: sku: not a SKU (2-32 letters, digits and dashes): 'fuse 16a'",
            "items-bad.csv:4: unit: unknown unit 'dozen' (use ea, box, pack, pair, set, roll, m, kg, l)",
            "items-bad.csv:5: unit_cost: not a number: 'abc'",
            "items-bad.csv:6: sku: FUSE-10A appears again (first on line 2)",
            "items-bad.csv:7: supplier: no such supplier: ZETA",
        ])
        self.assertIsNone(item_repo.find(self.conn, "FUSE-10A"))

    def test_max_errors(self):
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, fixture("items-bad.csv"), self.config(**{"import.max_errors": "2"}))
        self.assertEqual(len(caught.exception.problems), 2)

    def test_existing_items_need_update(self):
        path = self.write("helmet.csv", "sku,name,category,unit_cost\nHELMET,Safety helmet EN 397 yellow,safety,13\n")
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(),
                         ["helmet.csv:2: sku: HELMET already exists (use --update to change it)"])
        outcome = import_items(self.conn, path, self.config(), update=True)
        self.assertEqual(outcome.updated, ["HELMET"])
        self.assertEqual(item_repo.get(self.conn, "HELMET").name, "Safety helmet EN 397 yellow")

    def test_dry_run_changes_nothing(self):
        outcome = import_items(self.conn, fixture("items-new.csv"), self.config(), dry_run=True)
        self.assertEqual(len(outcome.added), 3)
        self.assertIsNone(item_repo.find(self.conn, "FUSE-10A"))

    def test_delimiter_from_the_config(self):
        outcome = import_items(self.conn, fixture("items-semicolon.csv"), self.config(**{"import.delimiter": ";"}))
        self.assertEqual(outcome.added, ["TIE-200"])

    def test_header_problems(self):
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, fixture("items-unknown-column.csv"), self.config())
        self.assertEqual(caught.exception.lines(), ["items-unknown-column.csv:1: unknown column: colour"])
        path = self.write("short.csv", "sku,name\nA-1,A\n")
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(), ["short.csv:1: missing column: category"])

    def test_empty_files(self):
        for name, content, problem in (("empty.csv", "", "1: the file is empty"),
                                       ("header.csv", "sku,name,category\n\n", "2: no rows to import")):
            with self.assertRaises(ImportFailed, msg=name) as caught:
                import_items(self.conn, self.write(name, content), self.config())
            self.assertEqual(caught.exception.lines(), ["%s:%s" % (name, problem)])

    def test_quoted_line_breaks_keep_line_numbers(self):
        path = self.write("notes.csv", 'sku,name,category\nA-1,"Two\nlines",misc\nbad sku,B,misc\n')
        with self.assertRaises(ImportFailed) as caught:
            import_items(self.conn, path, self.config())
        self.assertEqual(caught.exception.problems[0][0], 4)

    def test_command(self):
        result = self.stock("import", "items", fixture("items-new.csv"), "--dry-run")
        self.assertEqual(result.out, "would import 3 items (3 new, 0 updated)\n")
        result = self.stock("import", "items", fixture("items-bad.csv"))
        self.assertEqual(result.code, 2)
        self.assertEqual(result.err.splitlines()[0],
                         "stock: items-bad.csv:3: sku: not a SKU (2-32 letters, digits and dashes): 'fuse 16a'")
        self.assertEqual(len(result.err.splitlines()), 5)


class StockImportTest(StockroomTest):
    def test_delivery(self):
        count = import_stock(self.conn, fixture("stock-delivery.csv"), self.config())
        self.assertEqual(count, 3)
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", Location("EAST", "R-02")), 50)
        self.assertEqual(stock_repo.on_hand(self.conn, "NUT-M8"), 300)
        self.assertEqual(item_repo.get(self.conn, "HELMET").unit_cost, Decimal("12.2000"))
        self.assertEqual([m.reference for m in movement_repo.search(self.conn, kinds=["receive"])][-3:],
                         ["PO-88", "PO-88", "PO-89"])

    def test_all_or_nothing(self):
        with self.assertRaises(ImportFailed) as caught:
            import_stock(self.conn, fixture("stock-bad.csv"), self.config())
        self.assertEqual(caught.exception.lines(), [
            "stock-bad.csv:3: no such bin: EAST/Z-99",
            "stock-bad.csv:4: no such item: NOPE-1",
            "stock-bad.csv:5: qty: must be more than zero: 0",
        ])
        self.assertEqual(stock_repo.on_hand(self.conn, "NUT-M8"), 150)

    def test_dry_run(self):
        result = self.stock("import", "stock", fixture("stock-delivery.csv"), "--dry-run")
        self.assertEqual(result.out, "would receive 3 rows\n")
        self.assertEqual(stock_repo.on_hand(self.conn, "NUT-M8"), 150)
