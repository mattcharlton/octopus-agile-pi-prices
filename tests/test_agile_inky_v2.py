import datetime as dt
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import agile_inky_v2 as app


class AgileTests(unittest.TestCase):
    def setUp(self):
        self.start = dt.datetime(2026, 12, 17, 16, tzinfo=app.UTC)
        self.rates = {self.start + i * app.SLOT: i - 8.0 for i in range(48)}

    def test_roundtrip_and_window(self):
        self.assertEqual(app.validate(app.encode_rates(self.rates)), self.rates)
        values = app.window(self.rates, self.start + app.SLOT)
        self.assertEqual(values[0], -7.0)
        self.assertIsNone(values[-1])

    def test_bounds_include_extremes(self):
        for values in ([99.8, 30], [-12.5, 100], [None] * 48, [0] * 48):
            lo, hi = app.scale_bounds(values)
            self.assertLess(hi, float('inf'))
            self.assertLess(lo, hi)
            self.assertLessEqual(lo, 0)
            for p in values:
                if p is not None:
                    self.assertLessEqual(lo, p)
                    self.assertGreaterEqual(hi, p)

    def test_cache_roundtrip_and_mismatch(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'cache.json'
            app.write_cache(path, self.rates, self.start, 'TEST', 'M')
            self.assertEqual(app.read_cache(path, 'TEST', 'M'), (self.rates, self.start))
            self.assertEqual(app.read_cache(path, 'TEST', 'A'), ({}, None))
            path.write_text('{"tariff":"TEST","region":"M","rates":[{"valid_from":42}]}')
            self.assertEqual(app.read_cache(path, 'TEST', 'M'), ({}, None))

    def test_fetch_rejects_no_current_rate(self):
        with patch.object(app, 'urlopen'), patch.object(app.json, 'load', return_value={
            'results': app.encode_rates({self.start + app.SLOT: 24.0}), 'next': None
        }):
            with self.assertRaises(ValueError):
                app.fetch_rates('TEST', 'M', self.start)

    def test_fetch_success(self):
        with patch.object(app, 'urlopen'), patch.object(app.json, 'load', return_value={
            'results': app.encode_rates(self.rates), 'next': None
        }):
            self.assertEqual(app.fetch_rates('TEST', 'M', self.start), self.rates)

    def test_dst_slots(self):
        start = dt.datetime(2026, 10, 25, 0, tzinfo=app.UTC)
        self.assertEqual(start.astimezone(app.UK).hour, 1)
        self.assertEqual((start + 2 * app.SLOT).astimezone(app.UK).hour, 1)

    def test_render(self):
        for size in [(212, 104), (250, 122)]:
            for values in [[100.0] * 48, [-12.0] + [100.0] * 47,
                           [25.0] * 5 + [None] * 43, [None] * 48]:
                with self.subTest(size=size):
                    image = app.render(size, values, self.start, self.start, 'DEMO')
                    self.assertEqual(image.size, size)
                    self.assertEqual(image.mode, 'P')
                    self.assertEqual(set(image.getdata()), {0, 1})

if __name__ == '__main__':
    unittest.main()
