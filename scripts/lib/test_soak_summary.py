"""Tests for soak_summary.py: python3 -m unittest scripts/lib/test_soak_summary.py (from the repo root)."""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import soak_summary  # noqa: E402

SAMPLES = """time,ue,target,rtt_ms,loss_pct,dl_mbps
2026-12-16T20:00:00,1,gateway,30.0,0,
2026-12-16T20:00:00,2,gateway,32.0,0,
2026-12-16T20:00:00,1,internet,45.0,0,
2026-12-16T20:00:00,1,iperf,,,20.0
2026-12-16T20:00:00,2,iperf,,,4.8
2026-12-16T20:01:00,1,gateway,40.0,10,
2026-12-16T20:01:00,2,gateway,,,
2026-12-16T20:01:00,1,internet,,100,
2026-12-16T20:01:00,1,iperf,,,22.0
2026-12-16T20:01:00,2,iperf,,,
2026-12-16T21:00:00,1,gateway,26.0,0,
2026-12-16T21:00:00,2,gateway,34.0,0,
"""

EVENTS = """2026-12-16T19:59:00 UP network up
2026-12-16T20:00:30 HEARTBEAT ue1=30ms ue2=31ms
2026-12-16T20:01:10 CHECK_FAIL ue2: no reply from 10.46.0.1 (1/3)
2026-12-16T20:01:30 RESTART_RAN ue2: no reply from 10.46.0.1
2026-12-16T20:02:30 RAN_UP ue1=10.45.0.2 ue2=10.46.0.2
2026-12-16T20:30:00 RESTART_RAN srsue not running
2026-12-16T20:30:50 RAN_UP ue1=10.45.0.2 ue2=10.46.0.2
2026-12-16T20:40:00 RESTART_IPERF 10.46.0.1:5202
"""


class SoakSummaryTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.mkdtemp()
        self.csv = os.path.join(d, "samples.csv")
        self.log = os.path.join(d, "events.log")
        with open(self.csv, "w") as f:
            f.write(SAMPLES)
        with open(self.log, "w") as f:
            f.write(EVENTS)
        self.s = soak_summary.summarise(self.csv, self.log)

    def test_counts_restarts(self):
        self.assertEqual(self.s["ran_restarts"], 2)
        self.assertEqual(self.s["iperf_restarts"], 1)
        self.assertEqual(self.s["core_restarts"], 0)

    def test_gateway_stats_per_ue(self):
        ue1 = self.s["ues"]["1"]
        self.assertAlmostEqual(ue1["rtt_avg"], 32.0)
        self.assertAlmostEqual(ue1["rtt_max"], 40.0)
        self.assertAlmostEqual(ue1["availability"], 1.0)
        self.assertAlmostEqual(ue1["loss_avg"], 10 / 3)

    def test_empty_fields_count_as_failures(self):
        ue2 = self.s["ues"]["2"]
        self.assertAlmostEqual(ue2["availability"], 2 / 3)
        self.assertEqual(ue2["gateway_samples"], 3)
        self.assertAlmostEqual(self.s["ues"]["1"]["internet_ok"], 0.5)

    def test_iperf_mean(self):
        self.assertAlmostEqual(self.s["ues"]["1"]["dl_mean"], 21.0)
        self.assertAlmostEqual(self.s["ues"]["2"]["dl_mean"], 4.8)
        self.assertEqual(self.s["ues"]["2"]["dl_failed"], 1)

    def test_duration_from_first_to_last_sample(self):
        self.assertAlmostEqual(self.s["hours"], 1.0)

    def test_markdown_mentions_restarts(self):
        md = soak_summary.markdown(self.s)
        self.assertIn("RAN restarts | 2", md)
        self.assertIn("| UE2 |", md)

    def test_missing_events_log(self):
        s = soak_summary.summarise(self.csv, os.path.join(os.path.dirname(self.csv), "none.log"))
        self.assertEqual(s["ran_restarts"], 0)


if __name__ == "__main__":
    unittest.main()
