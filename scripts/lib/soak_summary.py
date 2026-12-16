"""T35: summary of a soak test of the always-on network (scripts/soak.sh).

Inputs: samples.csv (time,ue,target,rtt_ms,loss_pct,dl_mbps; target is gateway, internet or iperf; a failed sample
has empty fields) and the watchdog's events.log for the same window ("<ISO time> <EVENT> <detail>").
Usage: python3 scripts/lib/soak_summary.py <samples.csv> <events.log>   (Markdown on stdout)
"""
import csv
import os
import statistics
import sys
from datetime import datetime


def _num(v):
    return float(v) if v not in (None, "") else None


def _ok(row):
    """A ping sample is a success if it has a loss figure below 100 %."""
    loss = _num(row["loss_pct"])
    return loss is not None and loss < 100


def summarise(samples_csv, events_log):
    with open(samples_csv) as f:
        rows = list(csv.DictReader(f))
    times = [datetime.fromisoformat(r["time"]) for r in rows]
    hours = (max(times) - min(times)).total_seconds() / 3600 if times else 0.0

    ues = {}
    for ue in sorted({r["ue"] for r in rows}, key=int):
        gw = [r for r in rows if r["ue"] == ue and r["target"] == "gateway"]
        inet = [r for r in rows if r["ue"] == ue and r["target"] == "internet"]
        ip = [r for r in rows if r["ue"] == ue and r["target"] == "iperf"]
        rtts = [_num(r["rtt_ms"]) for r in gw if _num(r["rtt_ms"]) is not None]
        losses = [_num(r["loss_pct"]) for r in gw if _num(r["loss_pct"]) is not None]
        dls = [_num(r["dl_mbps"]) for r in ip if _num(r["dl_mbps"]) is not None]
        ues[ue] = {
            "gateway_samples": len(gw),
            "availability": sum(map(_ok, gw)) / len(gw) if gw else None,
            "rtt_avg": statistics.mean(rtts) if rtts else None,
            "rtt_max": max(rtts) if rtts else None,
            "loss_avg": statistics.mean(losses) if losses else None,
            "internet_ok": sum(map(_ok, inet)) / len(inet) if inet else None,
            "dl_mean": statistics.mean(dls) if dls else None,
            "dl_min": min(dls) if dls else None,
            "dl_failed": len(ip) - len(dls),
        }

    events = {}
    if os.path.exists(events_log):
        with open(events_log) as f:
            for line in f:
                parts = line.split(maxsplit=2)
                if len(parts) >= 2:
                    events[parts[1]] = events.get(parts[1], 0) + 1
    return {
        "start": min(times).isoformat() if times else "",
        "end": max(times).isoformat() if times else "",
        "hours": hours,
        "ran_restarts": events.get("RESTART_RAN", 0),
        "ran_failed_restarts": events.get("RAN_FAIL", 0),
        "core_restarts": events.get("RESTART_CORE", 0),
        "iperf_restarts": events.get("RESTART_IPERF", 0),
        "ues": ues,
    }


def _f(v, fmt="{:.1f}", none="–"):
    return none if v is None else fmt.format(v)


def markdown(s):
    out = [
        f"Soak test from {s['start']} to {s['end']} ({s['hours']:.1f} h).",
        "",
        "| Watchdog | Count |",
        "|---|---|",
        f"| RAN restarts | {s['ran_restarts']} |",
        f"| RAN restarts that failed | {s['ran_failed_restarts']} |",
        f"| Core units restarted | {s['core_restarts']} |",
        f"| iperf3 servers restarted | {s['iperf_restarts']} |",
        "",
        "| UE | Reachable (gateway pings) | RTT avg / max (ms) | Loss avg (%) | Internet reachable | "
        "Download mean / min (Mbit/s) | Downloads failed |",
        "|---|---|---|---|---|---|---|",
    ]
    for ue, u in s["ues"].items():
        out.append(
            f"| UE{ue} | {_f(u['availability'], '{:.1%}')} of {u['gateway_samples']} | "
            f"{_f(u['rtt_avg'])} / {_f(u['rtt_max'])} | {_f(u['loss_avg'])} | {_f(u['internet_ok'], '{:.1%}')} | "
            f"{_f(u['dl_mean'])} / {_f(u['dl_min'])} | {u['dl_failed']} |")
    return "\n".join(out) + "\n"


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    sys.stdout.write(markdown(summarise(argv[1], argv[2])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
