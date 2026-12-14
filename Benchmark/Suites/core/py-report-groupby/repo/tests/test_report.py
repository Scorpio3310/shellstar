import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SALES = os.path.join(ROOT, "data", "sales.csv")


def report(*arguments):
    done = subprocess.run([sys.executable, "-m", "report", SALES] + list(arguments), cwd=ROOT,
                          capture_output=True, text=True, timeout=30)
    return done.returncode, done.stdout, done.stderr


class ReportTest(unittest.TestCase):
    def test_table(self):
        code, out, _ = report("--limit", "2")
        self.assertEqual(code, 0)
        self.assertEqual(out, "date        region  product  amount\n"
                              "----------  ------  -------  ------\n"
                              "2026-01-03  north   apples    12.50\n"
                              "2026-01-03  south   pears      8.20\n")

    def test_sort_by_amount(self):
        code, out, _ = report("--sort", "amount", "--desc", "--limit", "1", "--columns", "product,amount")
        self.assertEqual(code, 0)
        self.assertEqual(out.splitlines()[2], "apples    20.00")

    def test_group_by_region(self):
        code, out, _ = report("--group-by", "region")
        self.assertEqual(code, 0)
        self.assertEqual(out, "region  amount\n"
                              "------  ------\n"
                              "east     20.95\n"
                              "north    22.60\n"
                              "south    12.95\n")


if __name__ == "__main__":
    unittest.main()
