from __future__ import annotations

from stockroom.repo import locations as location_repo
from tests.helpers import StockroomTest


class WarehouseCommandTest(StockroomTest):
    def test_list(self):
        result = self.stock("warehouse", "list")
        self.assertEqual(result.code, 0, result.err)
        self.assertEqual(result.out,
                         "code  name            bins\n"
                         "----  --------------  ----\n"
                         "EAST  East depot         2\n"
                         "MAIN  Main warehouse     3\n")

    def test_add(self):
        result = self.stock("warehouse", "add", "north", "--name", "North yard")
        self.assertEqual(result.out, "added warehouse NORTH (North yard)\n")
        self.assertIn("NORTH  North yard         0", self.stock("warehouse", "list").out.splitlines())

    def test_add_twice(self):
        result = self.stock("warehouse", "add", "MAIN", "--name", "Main again")
        self.assertEqual((result.code, result.err), (2, "stock: warehouse already exists: MAIN\n"))


class BinCommandTest(StockroomTest):
    def test_add(self):
        result = self.stock("bin", "add", "main/c-07", "--note", "pallet  racking")
        self.assertEqual(result.out, "added bin MAIN/C-07\n")
        self.assertEqual(location_repo.bins(self.conn, "MAIN")[-1].note, "pallet racking")

    def test_add_to_unknown_warehouse(self):
        result = self.stock("bin", "add", "WEST/A-01")
        self.assertEqual((result.code, result.err), (2, "stock: no such warehouse: WEST\n"))

    def test_add_not_a_location(self):
        result = self.stock("bin", "add", "A-01")
        self.assertEqual((result.code, result.err), (2, "stock: location: not a location (WAREHOUSE/BIN): 'A-01'\n"))
