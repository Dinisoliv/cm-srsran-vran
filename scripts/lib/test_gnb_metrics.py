"""Tests for gnb_metrics.py: python3 -m unittest scripts/lib/test_gnb_metrics.py (from the repo root).

testdata/gnb_prio.txt: gNB console metrics from a 2-UE trial (10 MHz cell, 15 Mbit/s DL UDP to each UE,
UE 4601 at ARP priority 1, UE 4602 at 15): 4601 gets ~16 Mbit/s with an empty buffer, 4602 ~13 Mbit/s
while its buffer grows to ~6 MB, then both drain.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gnb_metrics  # noqa: E402

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "testdata", "gnb_prio.txt")


class GnbMetricsTest(unittest.TestCase):
    def setUp(self):
        with open(DATA) as f:
            self.lines = f.read().splitlines()

    def rows(self, rnti):
        return [l for l in self.lines if l.split()[:2] == ["1", rnti]]

    def test_dl_rates_prio(self):
        # A sweep window starts with the traffic (line 18: each UE's partial first second) and runs on into the drain.
        r = gnb_metrics.window_rates(self.lines[17:], ["4601", "4602"], "dl", seconds=20)
        self.assertAlmostEqual(r["4601"], 16.0, delta=0.3)
        self.assertAlmostEqual(r["4602"], 13.0, delta=0.3)

    def test_drain_tail_left_out(self):
        # Without the step length the window includes the backlog bursts after the step (23M, 29M for 4602).
        r = gnb_metrics.window_rates(self.lines[17:], ["4602"], "dl", seconds=20)
        self.assertLess(r["4602"], 13.5)

    def test_starved_ue_has_a_low_rate_not_none(self):
        row = "   1 4603 |  15 1.0   28   {}   20    0   0%  2.1M |  44.9  -0.4   1   27  63.0k   16    0   0%      0   422n  n/a"
        lines = [row.format("400k")] * 10 + [row.format("0")] * 5
        r = gnb_metrics.window_rates(lines, ["4603"], "dl", seconds=15)
        self.assertAlmostEqual(r["4603"], 9 * 0.4 / 14, places=3)   # first row left out: 9 x 0.4 + 5 x 0 over 14

    def test_missing_rnti(self):
        self.assertIsNone(gnb_metrics.window_rates(self.lines, ["4603"], "dl")["4603"])

    def test_units(self):
        self.assertEqual(gnb_metrics.mbps("17k"), 0.017)
        self.assertEqual(gnb_metrics.mbps("6.2M"), 6.2)
        self.assertEqual(gnb_metrics.mbps("0"), 0.0)
        self.assertEqual(gnb_metrics.mbps("1.2G"), 1200.0)
        self.assertEqual(gnb_metrics.nbytes("3.87M"), 3870000)
        self.assertEqual(gnb_metrics.nbytes("265k"), 265000)
        self.assertEqual(gnb_metrics.nbytes("990"), 990)

    def test_ul_rate_column(self):
        first = self.rows("4601")[0]   # UL brate 63.0k in the first row
        self.assertAlmostEqual(gnb_metrics.ul_mbps(first.split()), 0.063)

    def test_buffer_drained(self):
        self.assertLess(gnb_metrics.max_dl_buffer(self.lines[-2:], ["4601", "4602"]), 300_000)
        self.assertGreater(gnb_metrics.max_dl_buffer(self.lines[30:40], ["4601", "4602"]), 1_000_000)

    def test_buffer_missing_rnti_is_zero(self):
        self.assertEqual(gnb_metrics.max_dl_buffer(self.lines, ["4609"]), 0)


if __name__ == "__main__":
    unittest.main()
