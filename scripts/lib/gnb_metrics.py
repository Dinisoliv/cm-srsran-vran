#!/usr/bin/env python3
"""Read the srsRAN gNB's per-UE console metrics (gnb.out, one row per UE per second) for T16's sweep.

A row:  pci rnti | cqi ri mcs brate ok nok (%) dl_bs | pusch rsrp ri mcs brate ok nok (%) bsr ta phr
        1   4601 |  15 1.0  28   16M ...         1.98k |  42.1 ...      63.0k ...
Rates have k/M/G suffixes (bit/s), the DL buffer (dl_bs) k/M (bytes).

    gnb_metrics.py rates <file> <from_line> <to_line> <dl|ul> <seconds> <rnti>...   # "rnti mbps", "-" if no row
    gnb_metrics.py buffer <file> <from_line> <to_line> <rnti>...          # largest last dl_bs, bytes
Lines are counted from 1; from_line and to_line are inclusive (0 for to_line means the end of the file).
"""
import sys

UNITS = {"k": 1e3, "M": 1e6, "G": 1e9}


def _value(text: str) -> float:
    if text and text[-1] in UNITS:
        return float(text[:-1]) * UNITS[text[-1]]
    return float(text)


def mbps(text: str) -> float:
    """A gNB rate field (bit/s, e.g. 17k, 6.2M) in Mbit/s."""
    return round(_value(text) / 1e6, 6)


def nbytes(text: str) -> int:
    """A gNB buffer field (bytes, e.g. 3.87M) as bytes."""
    return int(round(_value(text)))


def _row(line: str):
    f = line.split()
    if len(f) > 11 and f[0] == "1" and f[2] == "|" and f[11] == "|":
        return f
    return None


def dl_mbps(f) -> float:
    return mbps(f[6])


def ul_mbps(f) -> float:
    try:
        return mbps(f[16])
    except ValueError:   # n/a when the UE sent nothing
        return 0.0


def window_rates(lines, rntis, direction, seconds=None):
    """Mean Mbit/s per RNTI over a step: one row per UE per second, so a UE's rows are its seconds.

    The window starts just before the traffic: the UE's first row is a partial second and is left out. With
    seconds (the step's length), only the rows up to that second count, so the queue draining after the step
    does not; without it, the last row is left out too. Every counted second counts, however low (a UE the
    scheduler starves shows its low rate). None for an RNTI with no row to count (not in the window, e.g.
    after it registered again with a new C-RNTI).
    """
    get = dl_mbps if direction == "dl" else ul_mbps
    seen = {r: [] for r in rntis}
    for line in lines:
        f = _row(line)
        if f and f[1] in seen:
            seen[f[1]].append(get(f))
    out = {}
    for r, v in seen.items():
        v = v[1:seconds] if seconds else v[1:-1]
        out[r] = sum(v) / len(v) if v else None
    return out


def max_dl_buffer(lines, rntis) -> int:
    """The largest of the RNTIs' last dl_bs (bytes); 0 for RNTIs without a row."""
    last = {}
    for line in lines:
        f = _row(line)
        if f and f[1] in rntis:
            last[f[1]] = nbytes(f[10])
    return max(last.values(), default=0)


def _lines(path, first, last):
    with open(path, errors="replace") as fh:
        lines = fh.read().splitlines()
    return lines[max(first, 1) - 1:(last or len(lines))]


def main(argv) -> int:
    if len(argv) >= 7 and argv[1] == "rates":
        lines = _lines(argv[2], int(argv[3]), int(argv[4]))
        for rnti, v in window_rates(lines, argv[7:], argv[5], int(argv[6]) or None).items():
            print(rnti, "-" if v is None else f"{v:.2f}")
        return 0
    if len(argv) >= 5 and argv[1] == "buffer":
        print(max_dl_buffer(_lines(argv[2], int(argv[3]), int(argv[4])), argv[5:]))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
