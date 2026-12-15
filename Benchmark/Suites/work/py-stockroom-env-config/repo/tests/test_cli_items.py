from __future__ import annotations

from decimal import Decimal

from stockroom.repo import items as item_repo
from tests.helpers import StockroomTest


class ItemCommandTest(StockroomTest):
    def test_list(self):
        result = self.stock("item", "list")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "sku         name                                           category     unit  supplier  on_hand\n"
                         "----------  ---------------------------------------------  -----------  ----  --------  -------\n"
                         "BOLT-M8     Hex bolt M8 x 40, zinc plated                  fasteners    ea    ACME          620\n"
                         "CABLE-3G15  Installation cable 3G1.5 mm2, grey PVC sheath  cable        m     NORD          330\n"
                         "GLOVE-L     Work gloves, nitrile coated, size L            safety       pair  ACME           40\n"
                         "HELMET      Safety helmet EN 397 white                     safety       ea    NORD            6\n"
                         "NUT-M8      Hex nut M8                                     fasteners    ea    ACME          150\n"
                         "TAPE-PVC    PVC insulating tape 19mm blue                  consumables  roll  NORD           18\n"
                         "WASHER-M8   Washer M8                                      fasteners    ea    ACME          900\n")

    def test_list_one_category(self):
        result = self.stock("item", "list", "--category", "safety")
        self.assertEqual(result.out,
                         "sku      name                                 category  unit  supplier  on_hand\n"
                         "-------  -----------------------------------  --------  ----  --------  -------\n"
                         "GLOVE-L  Work gloves, nitrile coated, size L  safety    pair  ACME           40\n"
                         "HELMET   Safety helmet EN 397 white           safety    ea    NORD            6\n")

    def test_list_with_retired(self):
        self.stock("item", "add", "OLD-1", "--name", "Discontinued clamp", "--category", "fasteners")
        self.stock("item", "retire", "OLD-1")
        self.assertNotIn("OLD-1", self.stock("item", "list").out)
        lines = self.stock("item", "list", "--all", "--supplier", "").out.splitlines()
        self.assertIn("OLD-1       Discontinued clamp (retired)                   fasteners    ea                    0",
                      lines)

    def test_add_and_show(self):
        result = self.stock("item", "add", "fuse-10a", "--name", "  Fuse  10A  ", "--category", "Electrical",
                            "--supplier", "nord", "--cost", "0.455", "--reorder-point", "50", "--reorder-qty", "200")
        self.assertEqual((result.code, result.out), (0, "added FUSE-10A (Fuse 10A)\n"))
        self.stock("receive", "FUSE-10A", "30", "--to", "MAIN/A-02")
        self.assertEqual(self.stock("item", "show", "fuse-10a").out,
                         "sku:         FUSE-10A\n"
                         "name:        Fuse 10A\n"
                         "category:    electrical\n"
                         "unit:        ea\n"
                         "supplier:    NORD\n"
                         "unit cost:   0.4550\n"
                         "reorder at:  50 (order 200)\n"
                         "status:      active\n"
                         "on hand:     30 ea\n"
                         "value:       13.65\n"
                         "  MAIN/A-02              30\n")

    def test_add_twice(self):
        result = self.stock("item", "add", "HELMET", "--name", "Helmet", "--category", "safety")
        self.assertEqual((result.code, result.err), (2, "stock: item already exists: HELMET\n"))

    def test_add_with_unknown_supplier(self):
        result = self.stock("item", "add", "X-1", "--name", "X", "--category", "misc", "--supplier", "ZETA")
        self.assertEqual((result.code, result.err), (2, "stock: no such supplier: ZETA\n"))
        self.assertIsNone(item_repo.find(self.conn, "X-1"))

    def test_add_with_bad_values(self):
        for argv, message in (
            (["BAD SKU"], "sku: not a SKU (2-32 letters, digits and dashes): 'BAD SKU'"),
            (["X-1", "--unit", "dozen"], "unit: unknown unit 'dozen' (use ea, box, pack, pair, set, roll, m, kg, l)"),
            (["X-1", "--cost", "cheap"], "unit_cost: not a number: 'cheap'"),
            (["X-1", "--reorder-point", "-5"], "reorder_point: must not be negative: -5"),
        ):
            result = self.stock("item", "add", argv[0], "--name", "X", "--category", "misc", *argv[1:])
            self.assertEqual((result.code, result.err), (2, "stock: %s\n" % message), argv)

    def test_edit(self):
        result = self.stock("item", "edit", "helmet", "--cost", "13", "--supplier", "")
        self.assertEqual(result.out, "changed HELMET: supplier, unit_cost\n")
        item = item_repo.get(self.conn, "HELMET")
        self.assertEqual((item.unit_cost, item.supplier), (Decimal("13.0000"), None))

    def test_edit_nothing(self):
        result = self.stock("item", "edit", "HELMET")
        self.assertEqual(result.code, 2)
        self.assertTrue(result.err.startswith("stock: nothing to change"))

    def test_retire_with_stock(self):
        result = self.stock("item", "retire", "HELMET")
        self.assertEqual(result.code, 2)
        self.assertEqual(result.err, "stock: HELMET still has 6 on hand; ship or adjust it to zero first\n")


class SupplierCommandTest(StockroomTest):
    def test_list(self):
        self.assertEqual(self.stock("supplier", "list").out,
                         "code  name               email                lead_days\n"
                         "----  -----------------  -------------------  ---------\n"
                         "ACME  Acme Fasteners     orders@acme.example          5\n"
                         "NORD  Nordic Electrical\n")

    def test_add(self):
        result = self.stock("supplier", "add", "volt", "--name", "Volt Supplies", "--email", "sales@volt.example",
                            "--lead-days", "12")
        self.assertEqual(result.out, "added supplier VOLT (Volt Supplies)\n")
        self.assertIn("VOLT  Volt Supplies      sales@volt.example          12", self.stock("supplier", "list").out)

    def test_bad_email(self):
        result = self.stock("supplier", "add", "VOLT", "--name", "Volt", "--email", "volt.example")
        self.assertEqual(result.err, "stock: email: not an email address: 'volt.example'\n")
