#!/usr/bin/env python3
"""T16: 5G with N UEs (1-6) over ZMQ. GNU Radio broker between the gNB and the srsUEs.

Downlink: the gNB's tx (it binds 2000) is copied to every UE: UE i connects its rx to 2<i>00.
Uplink: UE i's tx (it binds 2<i>01) is scaled by ul_gain, the UEs are added, and the sum goes to the gNB's rx
(it connects to 2001). ul_gain is like path loss: the gNB's ZMQ radio ignores rx_gain, so the sum must stay
below full scale (0.1 per UE: at most 0.6 with 6 UEs).

Started by ./scripts/start_5g_multi_ue.sh (NUM_UES=N). gnuradio/multi_ue_broker.grc is the same broker for
2 UEs, drawn for GNU Radio Companion; both use the same ports and the XML-RPC server below.

    python3 -u gnuradio/multi_ue_broker.py --ues 3 [--ul-gain 0.1]
    python3 -c "import xmlrpc.client as x; x.ServerProxy('http://localhost:8099').set_ul_gain(0.05)"
"""
import argparse
import signal
import sys
import threading
from xmlrpc.server import SimpleXMLRPCServer

from gnuradio import blocks, gr, zeromq

MAX_UES = 6
XMLRPC_PORT = 8099
ZMQ_TIMEOUT_MS = 100


class MultiUeBroker(gr.top_block):
    def __init__(self, ues: int, ul_gain: float = 0.1):
        if not 1 <= ues <= MAX_UES:
            raise ValueError(f"ues must be 1..{MAX_UES}, not {ues}")
        gr.top_block.__init__(self, f"srsRAN 5G over ZMQ - {ues}-UE broker", catch_exceptions=True)
        self.ues = ues
        self.ul_gain = ul_gain
        item = gr.sizeof_gr_complex

        # Same ZMQ settings as the .grc: complex samples, no high-water mark (-1), 100 ms timeout, no tags.
        dl_from_gnb = zeromq.req_source(item, 1, "tcp://localhost:2000", ZMQ_TIMEOUT_MS, False, -1)
        self.ul_gains = []
        ul_to_gnb = zeromq.rep_sink(item, 1, "tcp://*:2001", ZMQ_TIMEOUT_MS, False, -1)
        ul_sum = blocks.add_cc(1) if ues > 1 else None
        for i in range(1, ues + 1):
            self.connect(dl_from_gnb, zeromq.rep_sink(item, 1, f"tcp://*:2{i}00", ZMQ_TIMEOUT_MS, False, -1))
            ul_from_ue = zeromq.req_source(item, 1, f"tcp://localhost:2{i}01", ZMQ_TIMEOUT_MS, False, -1)
            gain = blocks.multiply_const_cc(ul_gain)
            self.ul_gains.append(gain)
            self.connect(ul_from_ue, gain)
            self.connect(gain, (ul_sum, i - 1) if ul_sum else ul_to_gnb)
        if ul_sum:
            self.connect(ul_sum, ul_to_gnb)

    def get_ul_gain(self) -> float:
        return self.ul_gain

    def set_ul_gain(self, ul_gain: float) -> float:
        self.ul_gain = float(ul_gain)
        for gain in self.ul_gains:
            gain.set_k(self.ul_gain)
        return self.ul_gain


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--ues", type=int, required=True, help=f"number of UEs, 1..{MAX_UES}")
    parser.add_argument("--ul-gain", type=float, default=0.1, help="scale of each UE uplink (default 0.1)")
    args = parser.parse_args()
    if not 1 <= args.ues <= MAX_UES:
        parser.error(f"--ues must be 1..{MAX_UES}")

    tb = MultiUeBroker(args.ues, args.ul_gain)
    server = SimpleXMLRPCServer(("localhost", XMLRPC_PORT), allow_none=True, logRequests=False)
    server.register_instance(tb)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def stop(*_):
        tb.stop()
        tb.wait()
        sys.exit(0)

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    tb.start()
    print(f"Broker for {args.ues} UE(s) running, ul_gain {args.ul_gain}, XML-RPC on localhost:{XMLRPC_PORT}", flush=True)
    tb.wait()
    return 0


if __name__ == "__main__":
    sys.exit(main())
