import importlib
import unittest


def pager():
    return importlib.import_module("pager")


class FixedTest(unittest.TestCase):
    def test_first_page(self):
        self.assertEqual(pager().paginate(list(range(25)), 1, 10), list(range(10)))

    def test_middle_page(self):
        self.assertEqual(pager().paginate(list(range(25)), 2, 10), list(range(10, 20)))

    def test_last_partial_page(self):
        self.assertEqual(pager().paginate(list(range(25)), 3, 10), [20, 21, 22, 23, 24])

    def test_page_count_rounds_up(self):
        self.assertEqual(pager().page_count(25, 10), 3)
        self.assertEqual(pager().page_count(1, 10), 1)
        self.assertEqual(pager().page_count(11, 10), 2)

    def test_page_count_exact(self):
        self.assertEqual(pager().page_count(20, 10), 2)

    def test_page_past_the_last_is_refused(self):
        with self.assertRaises(ValueError):
            pager().paginate(list(range(25)), 4, 10)

    def test_one_item_a_page(self):
        items = ["a", "b", "c"]
        self.assertEqual([pager().paginate(items, n, 1) for n in (1, 2, 3)], [["a"], ["b"], ["c"]])

    def test_default_page_size(self):
        self.assertEqual(pager().paginate(list(range(15)), 2), list(range(10, 15)))


class UnchangedTest(unittest.TestCase):
    def test_page_zero_is_refused(self):
        with self.assertRaises(ValueError):
            pager().paginate([1, 2, 3], 0)

    def test_per_page_zero_is_refused(self):
        with self.assertRaises(ValueError):
            pager().page_count(10, 0)

    def test_negative_total_is_refused(self):
        with self.assertRaises(ValueError):
            pager().page_count(-1, 10)

    def test_no_items_is_one_empty_page(self):
        self.assertEqual(pager().page_count(0, 10), 1)
        self.assertEqual(pager().paginate([], 1, 10), [])

    def test_empty_list_has_no_second_page(self):
        with self.assertRaises(ValueError):
            pager().paginate([], 2, 10)


if __name__ == "__main__":
    unittest.main()
