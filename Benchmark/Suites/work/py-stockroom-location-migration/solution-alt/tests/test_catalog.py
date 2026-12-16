from __future__ import annotations

from decimal import Decimal

from stockroom.errors import AlreadyExists, NotFound, ValidationError
from stockroom.model import Item, Location
from stockroom.repo import items as item_repo
from stockroom.repo import locations as location_repo
from stockroom.repo import suppliers as supplier_repo
from stockroom.services import catalog
from tests.helpers import StockroomTest


class ItemRulesTest(StockroomTest):
    seeded = False

    def item(self, **changes):
        values = dict(sku="a-1", name="Thing", category="Misc")
        values.update(changes)
        return Item(**values).check()

    def test_cleans_fields(self):
        item = self.item(sku=" ab-12 ", name="  Hex   bolt ", category=" Fasteners ")
        self.assertEqual((item.sku, item.name, item.category), ("AB-12", "Hex bolt", "fasteners"))

    def test_sku_rules(self):
        for sku in ("A", "-AB", "A B", "Ä-1", "X" * 33, ""):
            with self.assertRaises(ValidationError, msg=sku):
                self.item(sku=sku)

    def test_unit_must_be_known(self):
        with self.assertRaises(ValidationError) as caught:
            self.item(unit="dozen")
        self.assertEqual(caught.exception.field, "unit")

    def test_name_must_not_be_empty(self):
        with self.assertRaises(ValidationError):
            self.item(name="   ")

    def test_negative_numbers(self):
        for field, value in (("unit_cost", Decimal("-1")), ("reorder_point", -1), ("reorder_qty", -1)):
            with self.assertRaises(ValidationError, msg=field):
                self.item(**{field: value})


class CatalogTest(StockroomTest):
    def test_add_item_stamps_it(self):
        item = catalog.add_item(self.conn, "clip-1", "Cable clip", "cable", unit_cost="0.015")
        self.assertEqual(item.created_at, "2026-03-14T12:00:00Z")
        self.assertEqual(item_repo.get(self.conn, "CLIP-1").unit_cost, Decimal("0.0150"))

    def test_add_item_rounds_the_cost_to_four_places(self):
        item = catalog.add_item(self.conn, "clip-2", "Cable clip", "cable", unit_cost="0.01235")
        self.assertEqual(item.unit_cost, Decimal("0.0124"))

    def test_add_item_twice(self):
        with self.assertRaises(AlreadyExists):
            catalog.add_item(self.conn, "helmet", "Helmet", "safety")

    def test_edit_item(self):
        item = catalog.edit_item(self.conn, "nut-m8", {"reorder_point": "250", "name": "Hex nut M8, zinc"})
        self.assertEqual((item.reorder_point, item.name), (250, "Hex nut M8, zinc"))
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").reorder_point, 250)

    def test_edit_refuses_other_fields(self):
        with self.assertRaises(ValidationError):
            catalog.edit_item(self.conn, "NUT-M8", {"sku": "NUT-M10"})

    def test_edit_checks_the_supplier(self):
        with self.assertRaises(NotFound):
            catalog.edit_item(self.conn, "NUT-M8", {"supplier": "ZETA"})
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").supplier, "ACME")

    def test_retire(self):
        catalog.add_item(self.conn, "old-1", "Old clamp", "fasteners")
        catalog.retire_item(self.conn, "OLD-1")
        self.assertFalse(item_repo.get(self.conn, "OLD-1").active)
        self.assertNotIn("OLD-1", [item.sku for item in item_repo.listing(self.conn)])
        self.assertIn("OLD-1", [item.sku for item in item_repo.listing(self.conn, include_retired=True)])

    def test_listing_filters(self):
        self.assertEqual([item.sku for item in item_repo.listing(self.conn, category="safety")], ["GLOVE-L", "HELMET"])
        self.assertEqual([item.sku for item in item_repo.listing(self.conn, supplier="NORD")],
                         ["CABLE-3G15", "HELMET", "TAPE-PVC"])
        self.assertEqual(item_repo.categories(self.conn), ["cable", "consumables", "fasteners", "safety"])

    def test_suppliers(self):
        catalog.add_supplier(self.conn, "volt", "Volt Supplies", lead_days="12")
        self.assertEqual(supplier_repo.get(self.conn, "VOLT").lead_days, 12)
        with self.assertRaises(AlreadyExists):
            catalog.add_supplier(self.conn, "VOLT", "Volt again")
        with self.assertRaises(ValidationError):
            catalog.add_supplier(self.conn, "WATT", "Watt", lead_days="soon")

    def test_warehouses_and_bins(self):
        catalog.add_warehouse(self.conn, "north", "North yard")
        catalog.add_bin(self.conn, "NORTH/Y-1", "  open  air ")
        found = location_repo.get_bin(self.conn, Location("NORTH", "Y-01"))
        self.assertEqual(found.note, "open air")
        self.assertEqual((found.aisle, found.rack, found.level), ("Y", 1, None))
        self.assertEqual(location_repo.bin_counts(self.conn), {"EAST": 2, "MAIN": 3, "NORTH": 1})
        with self.assertRaises(AlreadyExists):
            catalog.add_bin(self.conn, "north/y-1")
        with self.assertRaises(NotFound):
            catalog.add_bin(self.conn, "SOUTH/Y-1")

    def test_location_parsing(self):
        self.assertEqual(Location.parse(" main/a-01 "), Location("MAIN", "A-01"))
        self.assertEqual(str(Location("MAIN", "A-01")), "MAIN/A-01")
        self.assertEqual(Location.parse("MAIN/A 01"), Location("MAIN", "A-01"))
        self.assertEqual(Location.parse("main/b3/2"), Location("MAIN", "B-03-2"))
        for text in ("MAIN", "/A-01", "MAIN/", "MAIN/A 0", "MAIN/A-01-10", "MAIN/ABC-1"):
            with self.assertRaises(ValidationError, msg=text):
                Location.parse(text)
