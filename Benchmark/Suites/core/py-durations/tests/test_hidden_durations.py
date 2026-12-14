import importlib
import unittest


def durations():
    return importlib.import_module("durations")


def parse(text):
    return durations().parse_duration(text)


def fmt(seconds):
    return durations().format_duration(seconds)


class ParseTest(unittest.TestCase):
    def test_single_units(self):
        self.assertEqual([parse("90s"), parse("5m"), parse("2h"), parse("1d")], [90, 300, 7200, 86400])

    def test_parts_written_together(self):
        self.assertEqual(parse("1h30m"), 5400)
        self.assertEqual(parse("1d1h1m1s"), 90061)

    def test_parts_separated_by_spaces(self):
        self.assertEqual(parse("1h 5m"), 3900)
        self.assertEqual(parse("  2d 4h "), 187200)

    def test_upper_case_units(self):
        self.assertEqual(parse("1H"), 3600)
        self.assertEqual(parse("2D3M"), 172980)

    def test_decimals(self):
        self.assertEqual(parse("1.5h"), 5400)
        self.assertEqual(parse("1.25m"), 75)

    def test_rounded_down_to_whole_seconds(self):
        self.assertEqual(parse("0.5s"), 0)
        self.assertEqual(parse("1.9s"), 1)
        self.assertIsInstance(parse("1.9s"), int)

    def test_zero(self):
        self.assertEqual(parse("0s"), 0)

    def test_empty_and_bare_numbers_are_refused(self):
        for text in ("", "   ", "90", "1.5"):
            with self.assertRaises(ValueError, msg=repr(text)):
                parse(text)

    def test_order_and_repeats_are_refused(self):
        for text in ("1h1h", "30m1h", "1s1d"):
            with self.assertRaises(ValueError, msg=repr(text)):
                parse(text)

    def test_other_text_is_refused(self):
        for text in ("-5m", "1x", "1 h", "abc", "h", "1h30", "1.h", ".5h"):
            with self.assertRaises(ValueError, msg=repr(text)):
                parse(text)


class FormatTest(unittest.TestCase):
    def test_shortest_form(self):
        self.assertEqual([fmt(5400), fmt(86400), fmt(59), fmt(90061), fmt(3660)],
                         ["1h30m", "1d", "59s", "1d1h1m1s", "1h1m"])

    def test_zero(self):
        self.assertEqual(fmt(0), "0s")

    def test_negative_is_refused(self):
        with self.assertRaises(ValueError):
            fmt(-1)

    def test_round_trip(self):
        for seconds in (0, 1, 59, 60, 61, 3599, 3600, 86399, 86400, 90061, 1000000):
            self.assertEqual(parse(fmt(seconds)), seconds, seconds)


if __name__ == "__main__":
    unittest.main()
