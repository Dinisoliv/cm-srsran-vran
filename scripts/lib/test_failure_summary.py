#!/usr/bin/env python3
"""Tests for failure_summary.py (T23), on the first attempt of real failure-lab captures in testdata/.

    python3 -m unittest scripts/lib/test_failure_summary.py
"""
import os
import shutil
import sys
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import failure_summary  # noqa: E402

AUTH = "Result: Authentication reject after Authentication failure (MAC failure, cause #20)"


def pcap(name):
    return os.path.join(HERE, "testdata", f"failure_{name}.pcap")


@unittest.skipUnless(shutil.which("tshark"), "needs tshark")
class FailureSummaryTest(unittest.TestCase):
    def test_5g_wrong_k(self):
        self.assertEqual(failure_summary.verdict(pcap("5g_k")), AUTH)

    def test_5g_unknown_imsi(self):
        self.assertEqual(failure_summary.verdict(pcap("5g_imsi")),
                         "Result: Registration reject (cause #7 5GS services not allowed)")

    def test_5g_foreign_sim(self):
        self.assertEqual(failure_summary.verdict(pcap("5g_plmn-ue")),
                         "Result: Registration reject (cause #95 Semantically incorrect message)")

    def test_5g_foreign_cell(self):
        self.assertEqual(failure_summary.verdict(pcap("5g_plmn-cell")),
                         "Result: NGSetupFailure (unknown-PLMN-or-SNPN)")

    def test_4g_wrong_k(self):
        self.assertEqual(failure_summary.verdict(pcap("4g_k")), AUTH)

    def test_4g_unknown_imsi(self):
        self.assertEqual(failure_summary.verdict(pcap("4g_imsi")),
                         "Result: Attach reject (cause #8 EPS services and non-EPS services not allowed)")
        self.assertTrue(any("5001" in info for _, _, info in failure_summary.steps(pcap("4g_imsi"))))

    def test_4g_foreign_cell(self):
        self.assertEqual(failure_summary.verdict(pcap("4g_plmn-cell")),
                         "Result: S1SetupFailure (unknown-PLMN)")

    def test_steps_stop_after_first_attempt(self):
        s = failure_summary.steps(pcap("5g_k"))
        self.assertIn("UEContextReleaseComplete", s[-1][2])
        self.assertFalse(any("Device-Watchdog" in info or info.startswith("SACK") for _, _, info in s))


    def test_5g_registration_is_registered(self):
        # T12's successful registration: the 5G Registration accept is ciphered, the context setup is not.
        self.assertEqual(failure_summary.verdict(os.path.join(HERE, "../../captures/5g/registration_core_ngap_sbi_pfcp_gtpu.pcap")),
                         "Result: no reject (UE registered)")

    def test_4g_attach_is_registered(self):
        self.assertEqual(failure_summary.verdict(os.path.join(HERE, "../../captures/4g/attach_core_s1ap_gtpu.pcap")),
                         "Result: no reject (UE registered)")


class VerdictFromTest(unittest.TestCase):
    def test_reject_in_a_later_attempt_counts(self):
        first = ["InitialUEMessage, Registration request", "UEContextReleaseComplete"]
        later = first + ["InitialUEMessage, Registration request",
                         "DownlinkNASTransport, Registration reject (5GS services not allowed) [cause #7]"]
        fake = lambda pcap, first_attempt=True: [(i, 0.0, x) for i, x in enumerate(first if first_attempt else later)]
        with mock.patch.object(failure_summary, "steps", side_effect=fake):
            self.assertEqual(failure_summary.verdict("x.pcap"),
                             "Result: Registration reject (cause #7 5GS services not allowed)")

    def test_no_reject_registered(self):
        self.assertEqual(failure_summary.verdict_from(
            ["InitialUEMessage, Registration request", "DownlinkNASTransport, Registration accept"]),
            "Result: no reject (UE registered)")

    def test_nothing(self):
        self.assertEqual(failure_summary.verdict_from(["NGSetupRequest", "NGSetupResponse"]),
                         "Result: no reject found")


if __name__ == "__main__":
    unittest.main()
