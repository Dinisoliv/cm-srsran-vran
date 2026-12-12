#!/usr/bin/env python3
"""T16: summary of a saturation_sweep_5g.sh run, from its raw files; the sweep runs it at the end.

    python3 scripts/lib/sweep_summary.py results/5g_saturation/<label>/<timestamp>

Reads meta.txt (direction, rate, step length, and per UE "ue<i> <IMSI> <IP> <C-RNTI> arp=<n>"), windows.txt
(the gNB metrics lines of each step), gnb_metrics.txt, and the per-step iperf3, ping and CPU files. Writes
summary.csv, one row per step, repetition and active UE:
    k, rep, ue, arp, gnb_mbps (the gNB's rate over the step's seconds), udp_loss_pct, jitter_ms (iperf3),
    ping_avg_ms, ping_max_ms, ping_loss_pct, cpu_pct (the whole machine, 100 = all cores busy),
    cpu_top_proc_pct, cpu_top_proc (the busiest srsue/gnb/broker process, summed over its threads:
    100 = one core; above 100 does not mean that it is CPU-bound)
and prints a table per number of active UEs.
"""
import csv, json, os, re, statistics, sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gnb_metrics  # noqa: E402

out = sys.argv[1]
meta = open(os.path.join(out, "meta.txt")).read()
params = dict(kv.split("=", 1) for kv in re.search(r"^label=.*$", meta, re.M).group(0).split())
direction, rate, duration = params["dir"], float(params["rate_mbps"]), int(params["duration"])
ues = re.findall(r"^ue(\d+) \S+ \S+ (\S+) arp=(\S*)$", meta, re.M)
rntis = [rnti for _, rnti, _ in ues]
arps = [arp or "?" for _, _, arp in ues]

gnb = open(os.path.join(out, "gnb_metrics.txt"), errors="replace").read().splitlines()
clk = os.sysconf("SC_CLK_TCK")

def snap(path):   # time, (busy, total) jiffies of the machine, ticks per (name, pid)
    t, machine, procs = 0.0, (0, 0), {}
    for line in open(path):
        f = line.split()
        if f[0] == "time":
            t = float(f[1])
        elif f[0] == "cpu":
            v = [int(x) for x in f[1:9]]
            machine = (sum(v) - v[3] - v[4], sum(v))
        elif f[0] == "proc":
            procs[(f[1], f[2])] = int(f[3])
    return t, machine, procs

def cpu(step):    # machine busy %, and the busiest process as "name:%" (100 % = one core)
    (t0, m0, p0), (t1, m1, p1) = snap(f"{out}/cpu_{step}_start.txt"), snap(f"{out}/cpu_{step}_end.txt")
    total = 100 * (m1[0] - m0[0]) / max(m1[1] - m0[1], 1)
    top = max(((100 * (p1[k] - p0[k]) / (clk * max(t1 - t0, 1e-9)), k[0]) for k in p1 if k in p0), default=(0, "-"))
    return f"{total:.1f}", f"{top[0]:.1f}", top[1]

def num(x, fmt="{:.2f}"):
    return "" if x is None else fmt.format(x)

rows, table = [], defaultdict(lambda: defaultdict(list))
for line in open(os.path.join(out, "windows.txt")):
    step, first, last = line.split()
    k, rep = map(int, re.match(r"k(\d+)_r(\d+)", step).groups())
    window = gnb[int(first) - 1:int(last)]
    rates = gnb_metrics.window_rates(window, rntis[:k], direction, duration)
    cpu_total, cpu_top, cpu_top_name = cpu(step)
    for n in range(1, k + 1):
        loss = jitter = None
        try:
            text = open(f"{out}/{step}_ue{n}.json").read()
            data = json.loads(text[text.index("{"):])
            s = data["end"]["sum"]
            loss, jitter = s["lost_percent"], s["jitter_ms"]
        except (OSError, ValueError, KeyError):
            pass
        ping = open(f"{out}/{step}_ue{n}_ping.txt").read()
        rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/", ping)
        ploss = re.search(r"([\d.]+)% packet loss", ping)
        g = rates[rntis[n - 1]]
        if g is None:
            print(f"Warning: no gNB row for UE{n} (C-RNTI {rntis[n - 1]}) in {step}; did it register again?", file=sys.stderr)
        rows.append([k, rep, n, arps[n - 1], num(g), num(loss), num(jitter, "{:.3f}"),
                     rtt.group(2) if rtt else "", rtt.group(3) if rtt else "", ploss.group(1) if ploss else "",
                     cpu_total, cpu_top, cpu_top_name])
        for key, v in (("gnb", g), ("ping", float(rtt.group(2)) if rtt else None)):
            if v is not None:
                table[k][(key, n)].append(v)
        table[k][("cpu", 0)].append(float(cpu_total))

with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["k", "rep", "ue", "arp", "gnb_mbps", "udp_loss_pct", "jitter_ms", "ping_avg_ms", "ping_max_ms",
                "ping_loss_pct", "cpu_pct", "cpu_top_proc_pct", "cpu_top_proc"])
    w.writerows(rows)

mean = lambda v: statistics.mean(v) if v else None
nues = max(k for k in table)
print(f"\n{direction.upper()}, {rate:g} Mbit/s per UE. Delivered Mbit/s (gNB) and ping ms per UE, mean of the reps:")
print(f"{'k':>2} {'offered':>8} {'delivered':>10} {'CPU %':>6}  " + "  ".join(f"{'UE' + str(n):>12}" for n in range(1, nues + 1)))
for k in sorted(table):
    t = table[k]
    delivered = sum(mean(t[("gnb", n)]) or 0 for n in range(1, k + 1))
    cells = []
    for n in range(1, nues + 1):
        g, p = mean(t[("gnb", n)]), mean(t[("ping", n)])
        cells.append(f"{num(g, '{:.1f}') or '-':>5}/{num(p, '{:.0f}') or '-':>6}" if n <= k else f"{'':>12}")
    print(f"{k:>2} {k * rate:>8.0f} {delivered:>10.1f} {mean(t[('cpu', 0)]):>6.1f}  " + "  ".join(cells))
