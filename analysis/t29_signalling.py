#!/usr/bin/env python3
"""T29: time each 5G registration in a core capture, and count the core's SBI requests, per registration.

Usage: python3 analysis/t29_signalling.py <capture.pcap> <core> [...]     core: open5gs or free5gc
       python3 analysis/t29_signalling.py results/t29_signalling/ubuntu/free5gc.pcap free5gc \
                                          results/t29_signalling/ubuntu/open5gs.pcap open5gs
Writes summary.csv next to the first capture (one row per registration) and prints it. Needs tshark.

A capture holds one or more registrations (InitialUEMessage ... PDUSessionResourceSetupResponse). The first one
after the core started is "cold" (no NF addresses or OAuth2 tokens cached yet); the later ones are "warm".

Time in the core = the four waits for the AMF, between NGAP messages (NAS after Security Mode is ciphered, so the
messages are told apart by NGAP procedure and direction):
  auth    InitialUEMessage (Registration request)  -> DownlinkNASTransport (Authentication request)
  smc     UplinkNASTransport (Authentication resp.) -> DownlinkNASTransport (Security mode command)
  ctx     UplinkNASTransport (Security mode compl.) -> InitialContextSetupRequest (Registration accept)
  session first UplinkNASTransport after InitialContextSetupResponse (it carries the PDU session request)
          -> PDUSessionResourceSetupRequest
The UE's and the gNB's own steps (radio, RRC) are left out. SBI requests (HTTP/2) between the Registration request
and the PDUSessionResourceSetupResponse are counted in total, as NRF discovery (/nnrf-disc/) and as OAuth2 token
requests (/oauth2/token). Open5GS relays requests through its SCP, so each of its service calls appears twice.
"""
import csv
import os
import subprocess
import sys

SBI_PORT = {"open5gs": 7777, "free5gc": 8000}
INITIAL_UE, DL_NAS, UL_NAS, ICS, PDU_SETUP = 15, 4, 46, 14, 29


def tshark(pcap, args):
    out = subprocess.run(["tshark", "-r", pcap, *args], capture_output=True, text=True, check=True).stdout
    return [line.split("\t") for line in out.splitlines() if line]


def ngap_events(pcap):
    """(time, direction, procedure code) per NGAP message; a frame can carry several (SCTP bundling)."""
    events = []
    for t, codes, src in tshark(pcap, ["-Y", "ngap", "-T", "fields", "-e", "frame.time_relative",
                                       "-e", "ngap.procedureCode", "-e", "ip.src", "-E", "occurrence=a",
                                       "-E", "aggregator=,"]):
        direction = "ul" if src.split(",")[0] == "127.0.0.1" else "dl"   # the gNB is 127.0.0.1
        for c in codes.split(","):
            if c:
                events.append((float(t), direction, int(c)))
    return events


def registrations(events):
    """Split into registrations and find the step boundaries of each."""
    regs, i = [], 0
    while i < len(events):
        if events[i][2] != INITIAL_UE:
            i += 1
            continue
        t0 = events[i][0]

        def nxt(start, direction, code):
            for j in range(start, len(events)):
                if events[j][1] == direction and events[j][2] == code:
                    return j
                if j > start and events[j][2] == INITIAL_UE:   # next registration: this one is incomplete
                    return None
            return None
        a = nxt(i + 1, "dl", DL_NAS)
        b = a and nxt(a + 1, "ul", UL_NAS)
        c = b and nxt(b + 1, "dl", DL_NAS)
        d = c and nxt(c + 1, "ul", UL_NAS)
        e = d and nxt(d + 1, "dl", ICS)
        f = e and nxt(e + 1, "ul", ICS)
        g = f and nxt(f + 1, "ul", UL_NAS)
        h = g and nxt(g + 1, "dl", PDU_SETUP)
        k = h and nxt(h + 1, "ul", PDU_SETUP)
        if k is None:
            i += 1
            continue
        tt = [events[x][0] for x in (a, b, c, d, e, g, h, k)]
        regs.append({"t0": t0, "t_end": tt[7],
                     "auth_ms": (tt[0] - t0) * 1000, "smc_ms": (tt[2] - tt[1]) * 1000,
                     "ctx_ms": (tt[4] - tt[3]) * 1000, "session_ms": (tt[6] - tt[5]) * 1000,
                     "total_ms": (tt[7] - t0) * 1000})
        i = k + 1
    return regs


def sbi_counts(pcap, core, t0, t1):
    rows = tshark(pcap, ["-d", f"tcp.port=={SBI_PORT[core]},http2", "-Y",
                         f"http2.headers.method && frame.time_relative >= {t0} && frame.time_relative <= {t1}",
                         "-T", "fields", "-e", "http2.headers.path", "-E", "occurrence=a", "-E", "aggregator=|"])
    paths = [p for r in rows for p in r[0].split("|") if p]
    return len(paths), sum("/nnrf-disc/" in p for p in paths), sum("/oauth2/token" in p for p in paths)


def main(argv):
    if len(argv) < 2 or len(argv) % 2:
        sys.exit(__doc__)
    out = []
    for pcap, core in zip(argv[0::2], argv[1::2]):
        for n, r in enumerate(registrations(ngap_events(pcap)), 1):
            sbi, disc, token = sbi_counts(pcap, core, r["t0"], r["t_end"])
            core_ms = r["auth_ms"] + r["smc_ms"] + r["ctx_ms"] + r["session_ms"]
            out.append({"core": core, "registration": n, "state": "cold" if n == 1 else "warm",
                        **{k: f"{r[k]:.1f}" for k in ("auth_ms", "smc_ms", "ctx_ms", "session_ms")},
                        "core_ms": f"{core_ms:.1f}", "total_ms": f"{r['total_ms']:.1f}",
                        "sbi_requests": sbi, "nrf_discovery": disc, "oauth2_tokens": token})
    path = os.path.join(os.path.dirname(argv[0]), "summary.csv")
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(out[0]))
        w.writeheader()
        w.writerows(out)
    print(open(path).read().replace(",", "\t"), end="")
    print(f"-> {path}")


if __name__ == "__main__":
    main(sys.argv[1:])
