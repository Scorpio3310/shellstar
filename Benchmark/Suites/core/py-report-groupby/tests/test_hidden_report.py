import os
import subprocess
import sys
import unittest

ORDERS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "orders.csv")


def report(*arguments):
    done = subprocess.run([sys.executable, "-B", "-m", "report", ORDERS] + list(arguments), cwd=os.getcwd(),
                          capture_output=True, text=True, timeout=30)
    return done.returncode, done.stdout, done.stderr


def body(out):
    """The table's lines under its header and dashes."""
    return out.splitlines()[2:]


class GroupByTest(unittest.TestCase):
    def test_group_by_region(self):
        code, out, _ = report("--group-by", "region")
        self.assertEqual(code, 0)
        self.assertEqual(out, "region   amount\n"
                              "-------  ------\n"
                              "central    7.70\n"
                              "east      10.30\n"
                              "north     10.30\n"
                              "south     10.30\n"
                              "west       0.30\n")

    def test_group_by_product(self):
        code, out, _ = report("--group-by", "product")
        self.assertEqual(code, 0)
        self.assertEqual(out, "product  amount\n"
                              "-------  ------\n"
                              "dates     13.65\n"
                              "figs       7.35\n"
                              "kiwis     17.90\n")

    def test_sums_are_exact(self):
        code, out, _ = report("--group-by", "region", "--limit", "5")
        self.assertEqual(code, 0)
        self.assertIn("west       0.30", body(out))

    def test_sort_groups_by_amount(self):
        code, out, _ = report("--group-by", "region", "--sort", "amount")
        self.assertEqual(code, 0)
        self.assertEqual([line.split()[0] for line in body(out)], ["west", "central", "east", "north", "south"])

    def test_descending_keeps_equal_sums_in_name_order(self):
        code, out, _ = report("--group-by", "region", "--sort", "amount", "--desc")
        self.assertEqual(code, 0)
        self.assertEqual([line.split()[0] for line in body(out)], ["east", "north", "south", "central", "west"])

    def test_limit_after_sorting(self):
        code, out, _ = report("--group-by", "region", "--sort", "amount", "--desc", "--limit", "2")
        self.assertEqual(code, 0)
        self.assertEqual(body(out), ["east     10.30", "north    10.30"])

    def test_sort_by_the_grouped_column(self):
        code, out, _ = report("--group-by", "region", "--sort", "region", "--desc")
        self.assertEqual(code, 0)
        self.assertEqual([line.split()[0] for line in body(out)], ["west", "south", "north", "east", "central"])

    def test_unknown_group_column(self):
        code, out, err = report("--group-by", "city")
        self.assertEqual(code, 2)
        self.assertEqual(out, "")
        self.assertIn("report: unknown column: city", err)


class UnchangedTest(unittest.TestCase):
    def test_plain_table(self):
        code, out, _ = report("--limit", "3")
        self.assertEqual(code, 0)
        self.assertEqual(out, "date        region  product  amount\n"
                              "----------  ------  -------  ------\n"
                              "2026-02-01  west    figs       0.10\n"
                              "2026-02-01  east    figs       5.00\n"
                              "2026-02-02  west    kiwis      0.20\n")

    def test_columns(self):
        code, out, _ = report("--columns", "product,region", "--limit", "1")
        self.assertEqual(code, 0)
        self.assertEqual(out, "product  region\n-------  ------\nfigs     west\n")

    def test_sort_by_amount_descending(self):
        code, out, _ = report("--sort", "amount", "--desc", "--columns", "region,amount", "--limit", "2")
        self.assertEqual(code, 0)
        self.assertEqual(body(out), ["north    10.00", "south     8.05"])

    def test_sort_text_column(self):
        code, out, _ = report("--sort", "region", "--columns", "region", "--limit", "3")
        self.assertEqual(code, 0)
        self.assertEqual(body(out), ["central", "east", "east"])

    def test_limit_zero(self):
        code, out, _ = report("--limit", "0", "--columns", "amount")
        self.assertEqual(code, 0)
        self.assertEqual(out, "amount\n------\n")

    def test_unknown_sort_column(self):
        code, out, err = report("--sort", "city")
        self.assertEqual(code, 2)
        self.assertIn("report: unknown column: city", err)


if __name__ == "__main__":
    unittest.main()
