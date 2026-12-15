import unittest
import warnings

import shop
from shop.cart import Cart
from shop.checkout import amount_due
from shop.pricing import calc_total, compute_total


class ShopTest(unittest.TestCase):
    def test_compute_total(self):
        self.assertEqual(compute_total([(250, 2), (100, 1)], 10), 540)

    def test_old_name_still_works_and_warns(self):
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            self.assertEqual(calc_total([(250, 2)]), 500)
        self.assertTrue(any(issubclass(w.category, DeprecationWarning) for w in caught))

    def test_cart(self):
        self.assertEqual(Cart().add(1000, 3).total(), 3000)

    def test_checkout(self):
        self.assertEqual(amount_due([(2000, 3)]), 6954)

    def test_package_exports(self):
        self.assertIs(shop.compute_total, compute_total)


if __name__ == "__main__":
    unittest.main()
