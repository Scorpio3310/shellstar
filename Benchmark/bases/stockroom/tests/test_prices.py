from __future__ import annotations

import json
from decimal import Decimal

from stockroom import importer
from stockroom.errors import ImportFailed, NotFound, ValidationError
from stockroom.repo import prices as price_repo
from stockroom.repo import purchase_orders as po_repo
from stockroom.reports import prices as price_report
from stockroom.services import catalog, prices, purchasing, reorder
from tests.helpers import StockroomTest, fixture


class PriceListTest(StockroomTest):
    def test_set_and_replace(self):
        line = prices.set_price(self.conn, "acme", "glove-l", "2.20", pack="10", supplier_sku=" GL-NC-L ")
        self.assertEqual((line.supplier, line.sku, line.price, line.pack, line.supplier_sku, line.updated_at),
                         ("ACME", "GLOVE-L", Decimal("2.2000"), 10, "GL-NC-L", "2026-03-14T12:00:00Z"))
        prices.set_price(self.conn, "ACME", "GLOVE-L", "2.25")
        found = price_repo.find(self.conn, "ACME", "GLOVE-L")
        self.assertEqual((found.price, found.pack, found.supplier_sku), (Decimal("2.2500"), 1, None))

    def test_values_are_checked(self):
        cases = [
            (("ACME", "NUT-M8", "0"), "price: must be more than zero"),
            (("ACME", "NUT-M8", "-1"), "price: must not be negative: -1"),
            (("ACME", "NUT-M8", "a lot"), "price: not a number: 'a lot'"),
            (("ACME", "nut m8", "1"), "sku: not a SKU (2-32 letters, digits and dashes): 'nut m8'"),
        ]
        for args, message in cases:
            with self.assertRaises(ValidationError) as caught:
                prices.set_price(self.conn, *args)
            self.assertEqual(str(caught.exception), message)
        with self.assertRaises(ValidationError) as caught:
            prices.set_price(self.conn, "ACME", "NUT-M8", "0.03", pack=0)
        self.assertEqual(str(caught.exception), "pack: must be at least 1")
        with self.assertRaises(ValidationError) as caught:
            prices.set_price(self.conn, "ACME", "NUT-M8", "0.03", supplier_sku="x" * 33)
        self.assertEqual(str(caught.exception), "supplier_sku: longer than 32 characters")

    def test_records_must_exist(self):
        with self.assertRaises(NotFound):
            prices.set_price(self.conn, "WEST", "NUT-M8", "0.03")
        with self.assertRaises(NotFound):
            prices.set_price(self.conn, "ACME", "NOPE", "0.03")
        catalog.add_item(self.conn, "OLD-1", "Discontinued part", "misc")
        catalog.retire_item(self.conn, "OLD-1")
        with self.assertRaises(NotFound) as caught:
            prices.set_price(self.conn, "ACME", "OLD-1", "1")
        self.assertEqual(str(caught.exception), "no such active item: OLD-1")

    def test_remove(self):
        prices.set_price(self.conn, "NORD", "GLOVE-L", "2.45")
        prices.remove(self.conn, "nord", "glove-l")
        self.assertIsNone(price_repo.find(self.conn, "NORD", "GLOVE-L"))
        with self.assertRaises(ValidationError) as caught:
            prices.remove(self.conn, "NORD", "GLOVE-L")
        self.assertEqual(str(caught.exception), "sku: NORD does not list GLOVE-L")

    def test_change_against_the_unit_cost(self):
        self.assertEqual(price_report.change(Decimal("0.11"), Decimal("0.12")), "-8.3%")
        self.assertEqual(price_report.change(Decimal("0.13"), Decimal("0.12")), "+8.3%")
        self.assertEqual(price_report.change(Decimal("0.12"), Decimal("0.12")), "+0.0%")
        self.assertIsNone(price_report.change(Decimal("1"), Decimal("0")))


class OrderingFromPriceListsTest(StockroomTest):
    def setUp(self):
        super().setUp()
        importer.import_prices(self.conn, fixture("prices.csv"), self.config())
        self.order = purchasing.create(self.conn, "NORD").number

    def test_a_line_takes_the_list_price(self):
        order = purchasing.add_line(self.conn, self.order, "TAPE-PVC", 40)
        self.assertEqual(order.line("TAPE-PVC").unit_price, Decimal("1.0500"))
        order = purchasing.add_line(self.conn, self.order, "TAPE-PVC", 40, unit_price="0.99")
        self.assertEqual(order.line("TAPE-PVC").unit_price, Decimal("0.9900"))
        order = purchasing.add_line(self.conn, self.order, "HELMET", 2)
        self.assertEqual(order.line("HELMET").unit_price, Decimal("12.4000"))

    def test_whole_packs_only(self):
        with self.assertRaises(ValidationError) as caught:
            purchasing.add_line(self.conn, self.order, "TAPE-PVC", 45)
        self.assertEqual(str(caught.exception), "qty: NORD sells TAPE-PVC in packs of 10; 45 is not a whole number of packs")
        purchasing.add_line(self.conn, self.order, "TAPE-PVC", 50)

    def test_a_second_source(self):
        order = purchasing.add_line(self.conn, self.order, "BOLT-M8", 150)
        self.assertEqual((order.line("BOLT-M8").qty, order.line("BOLT-M8").unit_price), (150, Decimal("0.1300")))
        with self.assertRaises(ValidationError) as caught:
            purchasing.add_line(self.conn, self.order, "NUT-M8", 100)
        self.assertEqual(str(caught.exception), "sku: NUT-M8 is bought from ACME, not NORD")

    def test_suggestions_round_to_the_suppliers_pack(self):
        found = {suggestion.item.sku: suggestion.suggest for suggestion in reorder.suggestions(self.conn, self.config())}
        # NUT-M8: 200 + 1000 - 150 = 1050, in ACME's packs of 100; TAPE-PVC: 20 + 40 - 18 = 42, in NORD's tens.
        self.assertEqual(found, {"NUT-M8": 1100, "TAPE-PVC": 50})
        found = {suggestion.item.sku: suggestion.suggest
                 for suggestion in reorder.suggestions(self.conn, self.config(**{"reorder.pack_size": "25"}))}
        self.assertEqual(found, {"NUT-M8": 1100, "TAPE-PVC": 50})

    def test_a_suggested_draft_takes_list_prices(self):
        order = purchasing.from_suggestions(self.conn, "ACME", self.config())
        self.assertEqual([(line.sku, line.qty, line.unit_price) for line in order.lines],
                         [("NUT-M8", 1100, Decimal("0.0350"))])
        self.assertEqual(purchasing.total(order), Decimal("38.50"))


class DraftsForEverySupplierTest(StockroomTest):
    def setUp(self):
        super().setUp()
        importer.import_prices(self.conn, fixture("prices.csv"), self.config())
        catalog.add_item(self.conn, "BRUSH", "Paint brush 50mm", "consumables", unit_cost="1.90", reorder_point=10,
                         reorder_qty=20)

    def test_a_draft_per_supplier(self):
        drafts = purchasing.from_all_suggestions(self.conn, self.config())
        self.assertEqual([(order.number, order.supplier, [(line.sku, line.qty) for line in order.lines])
                          for order in drafts.orders],
                         [("PO-2026-0001", "ACME", [("NUT-M8", 1100)]), ("PO-2026-0002", "NORD", [("TAPE-PVC", 50)])])
        self.assertEqual((drafts.skipped, drafts.unsourced), ([], ["BRUSH"]))
        self.assertEqual(po_repo.get(self.conn, "PO-2026-0002").note, "from low-stock suggestions")

    def test_suppliers_under_the_minimum_order_are_left_out(self):
        drafts = purchasing.from_all_suggestions(self.conn, self.config(**{"reorder.min_order_value": "50"}))
        self.assertEqual([order.supplier for order in drafts.orders], ["NORD"])
        self.assertEqual(drafts.skipped, [("ACME", "the suggestions for ACME come to 38.50, under the minimum order "
                                                   "of 50.00")])

    def test_nothing_to_order(self):
        for sku in ("NUT-M8", "TAPE-PVC", "BRUSH"):
            catalog.edit_item(self.conn, sku, {"reorder_point": 0})
        drafts = purchasing.from_all_suggestions(self.conn, self.config())
        self.assertEqual((drafts.orders, drafts.skipped, drafts.unsourced), ([], [], []))


class PriceImportTest(StockroomTest):
    def test_import(self):
        outcome = importer.import_prices(self.conn, fixture("prices.csv"), self.config())
        self.assertEqual((len(outcome.added), outcome.changed, outcome.removed), (6, [], []))
        line = price_repo.find(self.conn, "ACME", "NUT-M8")
        self.assertEqual((line.price, line.pack, line.supplier_sku), (Decimal("0.0350"), 100, "DIN934-M8"))
        self.assertIsNone(price_repo.find(self.conn, "NORD", "TAPE-PVC").supplier_sku)

    def test_a_second_import_changes_lines(self):
        importer.import_prices(self.conn, fixture("prices.csv"), self.config())
        path = self.write("acme.csv", "supplier,sku,price,pack\nACME,BOLT-M8,0.115,100\nACME,GLOVE-L,2.20,10\n")
        outcome = importer.import_prices(self.conn, path, self.config())
        self.assertEqual((outcome.added, outcome.changed, outcome.removed),
                         ([("ACME", "GLOVE-L")], [("ACME", "BOLT-M8")], []))
        self.assertEqual(len(price_repo.listing(self.conn, supplier="ACME")), 4)

    def test_replace_makes_the_file_the_whole_list(self):
        importer.import_prices(self.conn, fixture("prices.csv"), self.config())
        path = self.write("acme.csv", "supplier,sku,price,pack\nACME,BOLT-M8,0.115,100\n")
        outcome = importer.import_prices(self.conn, path, self.config(), replace=True, dry_run=True)
        self.assertEqual(outcome.removed, [("ACME", "NUT-M8"), ("ACME", "WASHER-M8")])
        self.assertEqual(len(price_repo.listing(self.conn, supplier="ACME")), 3)
        importer.import_prices(self.conn, path, self.config(), replace=True)
        self.assertEqual([line.sku for line in price_repo.listing(self.conn)],
                         ["BOLT-M8", "BOLT-M8", "CABLE-3G15", "TAPE-PVC"])

    def test_every_bad_row_is_reported(self):
        path = self.write("prices.csv", "supplier,sku,price,pack\n"
                                        "ACME,BOLT-M8,0.11,100\n"
                                        "ACME,NUT-M8,free,100\n"
                                        "WEST,NUT-M8,0.03,\n"
                                        "ACME,HELMET,11.50,0\n"
                                        "acme,bolt-m8,0.10,100\n"
                                        "ACME,NOPE,1,\n")
        with self.assertRaises(ImportFailed) as caught:
            importer.import_prices(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(), [
            "prices.csv:3: price: not a number: 'free'",
            "prices.csv:4: no such supplier: WEST",
            "prices.csv:5: pack: must be at least 1",
            "prices.csv:6: ACME BOLT-M8 appears again (first on line 2)",
            "prices.csv:7: no such item: NOPE",
        ])
        self.assertEqual(price_repo.listing(self.conn), [])

    def test_columns(self):
        path = self.write("prices.csv", "supplier,sku,cost\nACME,BOLT-M8,0.11\n")
        with self.assertRaises(ImportFailed) as caught:
            importer.import_prices(self.conn, path, self.config())
        self.assertEqual(caught.exception.lines(), ["prices.csv:1: missing column: price",
                                                    "prices.csv:1: unknown column: cost"])


class PriceCommandTest(StockroomTest):
    def ok(self, *argv):
        result = self.stock(*argv)
        self.assertEqual((result.code, result.err), (0, ""), argv)
        return result.out

    def test_set_and_remove(self):
        self.assertEqual(self.ok("price", "set", "acme", "glove-l", "2.20", "--pack", "10", "--supplier-sku", "GL-NC-L"),
                         "ACME sells GLOVE-L at 2.2000 in packs of 10\n")
        self.assertEqual(self.ok("price", "set", "NORD", "GLOVE-L", "2.45"), "NORD sells GLOVE-L at 2.4500\n")
        self.assertEqual(self.ok("price", "remove", "NORD", "GLOVE-L"), "NORD no longer lists GLOVE-L\n")
        result = self.stock("price", "remove", "NORD", "GLOVE-L")
        self.assertEqual((result.code, result.err), (2, "stock: sku: NORD does not list GLOVE-L\n"))
        result = self.stock("price", "set", "ACME", "NUT-M8", "0")
        self.assertEqual((result.code, result.err), (2, "stock: price: must be more than zero\n"))

    def test_list(self):
        self.assertEqual(self.ok("import", "prices", fixture("prices.csv")), "imported 6 prices (6 new, 0 changed)\n")
        self.assertEqual(self.ok("price", "list", "--supplier", "acme"),
                         "supplier  sku        name                           supplier_sku  pack  price  unit_cost  "
                         "change  updated\n"
                         "--------  ---------  -----------------------------  ------------  ----  -----  ---------  "
                         "------  ----------\n"
                         "ACME      BOLT-M8    Hex bolt M8 x 40, zinc plated  DIN933-M8x40   100   0.11       0.12  "
                         "-8.3%   2026-03-14\n"
                         "ACME      NUT-M8     Hex nut M8                     DIN934-M8      100   0.04       0.04  "
                         "-12.5%  2026-03-14\n"
                         "ACME      WASHER-M8  Washer M8                                     500   0.02       0.02  "
                         "-10.0%  2026-03-14\n")
        self.assertEqual(self.ok("--set", "display.decimals=4", "price", "list", "--sku", "bolt-m8", "--format", "csv"),
                         "supplier,sku,name,supplier_sku,pack,price,unit_cost,change,updated\r\n"
                         "ACME,BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",DIN933-M8x40,100,0.1100,0.1200,-8.3%,2026-03-14\r\n"
                         "NORD,BOLT-M8,\"Hex bolt M8 x 40, zinc plated\",NB-8-40,50,0.1300,0.1200,+8.3%,2026-03-14\r\n")
        found = json.loads(self.ok("price", "list", "--supplier", "NORD", "--format", "json"))
        self.assertEqual(found[0], {"supplier": "NORD", "sku": "BOLT-M8", "name": "Hex bolt M8 x 40, zinc plated",
                                    "supplier_sku": "NB-8-40", "pack": 50, "price": "0.1300", "unit_cost": "0.1200",
                                    "change": "+8.3%", "updated": "2026-03-14"})

    def test_import_command(self):
        self.ok("import", "prices", fixture("prices.csv"))
        path = self.write("acme.csv", "supplier,sku,price,pack\nACME,BOLT-M8,0.115,100\n")
        self.assertEqual(self.ok("import", "prices", path, "--replace", "--dry-run"),
                         "would import 1 prices (0 new, 1 changed, 2 removed)\n")
        self.assertEqual(self.ok("import", "prices", path), "imported 1 prices (0 new, 1 changed)\n")

    def test_suggest_for_every_supplier(self):
        self.ok("import", "prices", fixture("prices.csv"))
        self.ok("item", "add", "BRUSH", "--name", "Paint brush 50mm", "--category", "consumables", "--cost", "1.90",
                "--reorder-point", "10", "--reorder-qty", "20")
        self.assertEqual(self.ok("--set", "reorder.min_order_value=50", "po", "suggest", "--all"),
                         "started PO-2026-0001 for NORD with 1 line\n"
                         "skipped ACME: the suggestions for ACME come to 38.50, under the minimum order of 50.00\n"
                         "no supplier to order from: BRUSH\n")
        for argv in (("po", "suggest"), ("po", "suggest", "ACME", "--all")):
            result = self.stock(*argv)
            self.assertEqual((result.code, result.err), (2, "stock: give a supplier or --all\n"))

    def test_nothing_to_suggest(self):
        for sku in ("NUT-M8", "TAPE-PVC"):
            self.ok("item", "edit", sku, "--reorder-point", "0")
        self.assertEqual(self.ok("po", "suggest", "--all"), "nothing needs ordering\n")
