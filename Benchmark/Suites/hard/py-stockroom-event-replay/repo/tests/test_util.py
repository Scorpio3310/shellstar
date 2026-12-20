from __future__ import annotations

import unittest
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal

from stockroom.errors import ValidationError
from stockroom.util import clock, dates, decimals, text


class DecimalsTest(unittest.TestCase):
    def test_parse(self):
        self.assertEqual(decimals.parse_decimal(" 12.50 "), Decimal("12.50"))
        self.assertEqual(decimals.parse_decimal("1,250.00"), Decimal("1250.00"))
        self.assertEqual(decimals.parse_decimal(7), Decimal(7))

    def test_parse_refuses(self):
        for value in ("", "abc", "1.2.3", "Infinity", "-1", None, 1.5, True):
            with self.assertRaises(ValidationError, msg=repr(value)):
                decimals.parse_decimal(value)
        self.assertEqual(decimals.parse_decimal("-1", allow_negative=True), Decimal("-1"))

    def test_rounding_is_half_up(self):
        self.assertEqual(decimals.cents(Decimal("0.125")), Decimal("0.13"))
        self.assertEqual(decimals.cents(Decimal("0.135")), Decimal("0.14"))
        self.assertEqual(decimals.cost(Decimal("0.00005")), Decimal("0.0001"))

    def test_places(self):
        self.assertEqual(decimals.places(Decimal("12.4"), 2), "12.40")
        self.assertEqual(decimals.places(Decimal("0.125"), 2), "0.13")
        self.assertEqual(decimals.places(Decimal("12.5"), 0), "13")

    def test_total_of_nothing(self):
        self.assertEqual(decimals.total([]), Decimal("0.00"))
        self.assertEqual(decimals.total([Decimal("0.10"), Decimal("0.20")]), Decimal("0.30"))

    def test_line_value(self):
        self.assertEqual(decimals.line_value(3, Decimal("0.3333")), Decimal("1.00"))
        self.assertEqual(decimals.stored(Decimal("1.5")), "1.5000")


class TextTest(unittest.TestCase):
    def test_codes(self):
        self.assertEqual(text.code(" main ", "warehouse"), "MAIN")
        self.assertEqual(text.code("a_1-b", "bin"), "A_1-B")
        with self.assertRaises(ValidationError):
            text.code("x" * 17, "bin")

    def test_names(self):
        self.assertEqual(text.name("  Hex   bolt\tM8 "), "Hex bolt M8")
        with self.assertRaises(ValidationError):
            text.name("x" * 121)

    def test_plural_and_lists(self):
        self.assertEqual((text.plural(1, "item"), text.plural(2, "item"), text.plural(2, "box", "boxes")),
                         ("1 item", "2 items", "2 boxes"))
        self.assertEqual(text.split_list(" sku, ,qty,"), ["sku", "qty"])


class DatesTest(unittest.TestCase):
    def test_stamp_round_trip(self):
        at = datetime(2026, 3, 14, 9, 30, tzinfo=timezone(timedelta(hours=2)))
        self.assertEqual(dates.stamp(at), "2026-03-14T07:30:00Z")
        self.assertEqual(dates.parse_stamp("2026-03-14T07:30:00Z"), at)

    def test_naive_datetimes_are_refused(self):
        with self.assertRaises(ValueError):
            dates.stamp(datetime(2026, 3, 14))

    def test_parse_date(self):
        with clock.frozen(datetime(2026, 3, 14, 0, 30, tzinfo=timezone.utc)):
            self.assertEqual(dates.parse_date("today"), date(2026, 3, 14))
            self.assertEqual(dates.parse_date("Yesterday"), date(2026, 3, 13))
        self.assertEqual(dates.parse_date("2026-02-28"), date(2026, 2, 28))
        with self.assertRaises(ValidationError):
            dates.parse_date("2026-02-30")

    def test_day_bounds(self):
        self.assertEqual(dates.start_of(date(2026, 3, 14)), "2026-03-14T00:00:00Z")
        self.assertEqual(dates.end_of(date(2026, 3, 31)), "2026-04-01T00:00:00Z")

    def test_display(self):
        self.assertEqual(dates.display("2026-03-14T07:30:59Z"), "2026-03-14 07:30")
        self.assertEqual(dates.display("2026-03-14T07:30:59Z", "%d/%m/%Y"), "14/03/2026 07:30")


class ClockTest(unittest.TestCase):
    def test_frozen_and_released(self):
        at = datetime(2026, 1, 1, 12, 0, 0, 999, tzinfo=timezone.utc)
        with clock.frozen(at):
            self.assertEqual(clock.now(), at.replace(microsecond=0))
        self.assertNotEqual(clock.now().year, 1)

    def test_frozen_needs_a_zone(self):
        with self.assertRaises(ValueError):
            with clock.frozen(datetime(2026, 1, 1)):
                pass
