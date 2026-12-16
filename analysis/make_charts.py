#!/usr/bin/env python3
"""T30: charts for the slides, from the files in results/. Writes analysis/charts/<name>.png.

Usage: python3 analysis/make_charts.py [name ...]        (default: every chart)
       ANALYSIS_REFS="origin/T29-free5gc" python3 analysis/make_charts.py    (data from an unmerged branch)

Each chart is one function below; analysis/README.md lists them with the slide they belong to.
"""
import statistics
import sys
from collections import defaultdict

import numpy as np

from common import C1, C2, C3, C4, C5, GEN, INK2, Missing, bar_labels, mean, measure, plt, read, rows, save

CHARTS = {}


def chart(fn):
    CHARTS[fn.__name__] = fn
    return fn


def grouped(ax, groups, series, values, colors, fmt="{:.1f}", width=0.8):
    """Grouped bars: values[s][g]. A 2 px surface gap between neighbours (edge in the surface colour)."""
    n = len(series)
    x = np.arange(len(groups))
    w = width / n
    for i, s in enumerate(series):
        b = ax.bar(x + (i - (n - 1) / 2) * w, values[s], w, label=s, color=colors[i], edgecolor="#fcfcfb",
                   linewidth=2)
        bar_labels(ax, b, fmt, 9 if n >= 3 else 10)
    ax.set_xticks(x, groups)
    return x


def panels(fig_title, series, colors, parts, fmt="{:.1f}"):
    """One small panel per unit: parts = [(title, ylabel, [group labels], {series: [values]})]."""
    fig, axes = plt.subplots(1, len(parts), figsize=(4.3 * len(parts), 5),
                             gridspec_kw={"width_ratios": [max(len(p[2]), 1.5) for p in parts]})
    for ax, (title, ylabel, groups, vals) in zip(axes, parts):
        grouped(ax, groups, series, vals, colors, fmt)
        ax.set_title(title)
        ax.set_ylabel(ylabel)
        ax.margins(y=0.3)
    axes[0].legend(loc="upper left", ncol=2, fontsize=10)
    fig.suptitle(fig_title, x=0.01, ha="left", fontsize=13)
    return fig


# --- Main slides -------------------------------------------------------------------------------------------------

@chart
def t15_4g_vs_5g():
    """T15: TCP throughput of 4G and 5G at each bandwidth, both directions."""
    r = {x["run"]: x for x in rows("results/t15/20261209-175506/summary.csv")}
    groups = ["5 MHz", "10 MHz", "20 MHz"]
    fig, axes = plt.subplots(1, 2, figsize=(12, 5), sharey=True)
    for ax, key, title in zip(axes, ["tcp_dl_mbps", "tcp_ul_mbps"], ["Downlink", "Uplink"]):
        v4 = [float(r[f"4g_bw{b}"][key]) for b in (5, 10, 20)]
        v5 = [np.nan, float(r["5g_bw10"][key]), float(r["5g_bw20"][key])]   # srsUE cannot do 5G at 5 MHz
        grouped(ax, groups, ["4G", "5G"], {"4G": v4, "5G": v5}, [GEN["4g"], GEN["5g"]])
        ax.set_title(f"TCP {title}")
        ax.text(0 + 0.2, 2, "n/a", ha="center", color=INK2, fontsize=10)
    axes[0].set_ylabel("Mbit/s")
    axes[0].legend(loc="upper left")
    fig.suptitle("The cell width decides. 5G's downlink is lower at the same width: 3 DMRS symbols and the PDCCH in "
                 "every slot,\nand the fallback DCI limited by CORESET#0 (docs/t15_radio_experiments.md)",
                 x=0.01, ha="left", fontsize=12)
    save(fig, "t15_4g_vs_5g", "results/t15/20261209-175506 (T15, one PC, ZMQ, max MCS 28)")


@chart
def t15_5g_potential():
    """What the 5G downlink would carry with the features srsUE over ZMQ cannot use: calculated with the TS 38.214
    TBS formula (analysis/tbs.py), which reproduces T15's measured transport block. Calculated bars are hatched."""
    from tbs import LTE_20MHZ_1LAYER_BITS, LTE_20MHZ_2LAYER_BITS, steps
    r = {x["run"]: x for x in rows("results/t15/20261209-175506/summary.csv")}
    left_steps, right_steps = steps()
    left_steps[0] = (left_steps[0][0], float(r["5g_bw20"]["dl_mac_mbps"]), "measured")
    fig, axes = plt.subplots(1, 2, figsize=(15, 6), gridspec_kw={"width_ratios": [1.4, 1]})

    def hbar(ax, y, v, color, kind):
        calc = kind == "calc"
        ax.barh(y, v, 0.7, color="#fcfcfb" if calc else color, edgecolor=color, hatch="///" if calc else None,
                linewidth=1.5)
        ax.annotate(f"{v:.0f}", (v, y), xytext=(4, 0), textcoords="offset points", va="center", fontsize=10,
                    color=INK2)

    def panel(ax, bars, title, xlabel):
        ys = np.arange(len(bars))[::-1]
        for y, (lbl, v, k, c) in zip(ys, bars):
            hbar(ax, y, v, c, k)
        ax.set_yticks(ys, [b[0] for b in bars], fontsize=9)
        ax.set_xlabel(xlabel)
        ax.set_title(title, fontsize=12)
        ax.grid(axis="x")
        ax.grid(axis="y", visible=False)
        ax.margins(x=0.13)

    # Left: like for like with 4G (64-QAM, 20 MHz): 1 layer, then 2 layers.
    lte1 = ("4G measured (T15): 100 PRB, 64-QAM, 1 layer", float(r["4g_bw20"]["dl_mac_mbps"]), "measured", C1)
    lte2 = ("4G calculated: 2 MIMO layers (TS 36.213)", LTE_20MHZ_2LAYER_BITS / 1000, "calc", C1)
    nr = [(lbl, v, k, C2) for lbl, v, k in left_steps]
    panel(axes[0], nr[:4] + [lte1] + nr[4:] + [lte2], "20 MHz, 64-QAM: 5G without srsUE's limits vs 4G",
          "Downlink MAC rate, Mbit/s (MCS 28, top of the 64-QAM table)")
    # Right: what 5G adds on top. 256-QAM and 4 layers exist in LTE-Advanced too; the 100 MHz carrier does not.
    panel(axes[1], [(lbl, v, "calc", C2) for lbl, v in right_steps], "Beyond: 256-QAM, 4 layers, 100 MHz",
          "Mbit/s, peak, every slot downlink")
    from matplotlib.patches import Patch
    axes[0].legend(handles=[Patch(facecolor=INK2, edgecolor=INK2, label="Measured"),
                            Patch(facecolor="#fcfcfb", edgecolor=INK2, hatch="///", label="Calculated (TBS formula)")],
                   loc="upper right", fontsize=10)
    fig.suptitle("Our 5G downlink is limited by srsUE and ZMQ, not by 5G. Peak rates from the 3GPP TBS formula, which gives "
                 "exactly T15's\nmeasured block (7941 bytes). 256-QAM and 4 layers also exist in LTE-Advanced; the "
                 "100 MHz carrier is 5G's own",
                 x=0.01, ha="left", fontsize=12)
    save(fig, "t15_5g_potential", "measured: results/t15/20261209-175506 (MAC rate); calculated: analysis/tbs.py "
                                  "(TS 38.214 5.1.3.2, TS 36.213 7.1.7.2). n78 is TDD: a real cell gives ~70-80% "
                                  "of this, minus control overhead")


@chart
def t15_mcs_cap():
    """T15: TCP throughput when the scheduler's maximum MCS is capped, 10 MHz cells."""
    r = {x["run"]: x for x in rows("results/t15/20261209-175506/summary.csv")}
    fig, axes = plt.subplots(1, 2, figsize=(12, 5), sharey=True)
    for ax, key, title in zip(axes, ["tcp_dl_mbps", "tcp_ul_mbps"], ["Downlink", "Uplink"]):
        for gen, label, color in (("4g", "4G", GEN["4g"]), ("5g", "5G", GEN["5g"])):
            # The MCS runs and the 10 MHz baseline (max MCS 28); not 4g_ul64qam, which changes something else.
            runs = [f"{gen}_mcs{m}" for m in (5, 10, 20)] + [f"{gen}_bw10"]
            pts = sorted((float(r[n]["max_mcs"]), float(r[n][key])) for n in runs if r[n]["status"] == "ok")
            ax.plot(*zip(*pts), marker="o", color=color, label=label)
        ax.set_title(f"TCP {title}, 10 MHz")
        ax.set_xlabel("Maximum MCS")
    axes[0].set_ylabel("Mbit/s")
    axes[0].legend(loc="upper left")
    save(fig, "t15_mcs_cap", "results/t15/20261209-175506 (T15)")


@chart
def t13_latency_sr():
    """T13: ping with the default 20 ms scheduling-request period and with 5 ms."""
    # Read from the ping output by hand into docs/radio_layers.md ("Check: a 5 ms SR period"); the runs were
    # not saved as files.
    data = {"4G": {"20 ms": (20.0, 30.0, 41.0), "5 ms": (19.8, 23.3, 37.2)},
            "5G": {"20 ms": (19.6, 30.0, 40.3), "5 ms": (19.3, 24.5, 67.4)}}
    fig, ax = plt.subplots(figsize=(9, 5))
    x = np.arange(2)
    w = 0.38
    for i, (sr, color) in enumerate((("20 ms", C4), ("5 ms", C3))):
        mins = [data[g][sr][0] for g in data]
        avgs = [data[g][sr][1] for g in data]
        b = ax.bar(x + (i - 0.5) * w, avgs, w, color=color, edgecolor="#fcfcfb", linewidth=2,
                   label=f"SR period {sr}")
        bar_labels(ax, b)
        ax.hlines(mins, x + (i - 0.5) * w - w / 2, x + (i - 0.5) * w + w / 2, colors=INK2, linestyles="dashed",
                  linewidth=1.2)
    ax.text(1.38, 19.6, "minimum\n(no SR wait)", fontsize=9, color=INK2, va="center")
    ax.set_xticks(x, list(data))
    ax.set_ylabel("Ping average (ms)")
    ax.set_xlim(-0.6, 1.9)
    ax.set_ylim(0, 38)
    ax.legend(loc="upper center", ncol=2)
    ax.set_title("Ping = ~19.5 ms fixed + the wait for an uplink scheduling-request slot")
    save(fig, "t13_latency_sr", "docs/radio_layers.md, 'Check: a 5 ms SR period' (T13, ping output read by hand)")


@chart
def t17_noise():
    """T17: MCS and throughput against SNR, downlink (two OLLA limits) and uplink."""
    # From the tables in docs/t17_channel_noise.md, which take one gNB metrics line per level from
    # results/t17_noise/manual_20261210 (stale lines after a link loss left out) and, for UL -3 and -6 dB,
    # from the scripted sweep results/t17_noise/20261210-135734.
    dl_snr = [22, 17, 12, 9, 6, 3]
    dl = {"OLLA cap 4 (default)": ([28, 24, 20, 20, 20, None], [29, 24, 18, 7.9, 4.9, 0]),
          "OLLA cap 15": ([28, 24, 20, 18, 13, 0], [29, 25, 17, 14, 10, 0.8])}
    ul_snr = [16, 11, 6, 3, 0, -3, -6, -9]
    ul = ([25, 14, 10, 7, 4, 0, 0, 0], [28.7, 13.6, 9.3, 6.5, 3.8, 1.7, 0.9, 0.5])
    fig, axes = plt.subplots(2, 2, figsize=(12, 8), sharex="col")
    for (label, (mcs, mbps)), color in zip(dl.items(), (C4, C2)):
        axes[0, 0].plot(dl_snr, [np.nan if m is None else m for m in mcs], marker="o", color=color, label=label)
        axes[1, 0].plot(dl_snr, mbps, marker="o", color=color, label=label)
    axes[1, 0].annotate("cap 4: UE lost\nat 3 dB", (3, 0), xytext=(7, 1.5), fontsize=9, color=INK2,
                        arrowprops=dict(arrowstyle="-", color=INK2))
    axes[0, 1].plot(ul_snr, ul[0], marker="o", color=C1, label="Uplink")
    axes[1, 1].plot(ul_snr, ul[1], marker="o", color=C1, label="Uplink")
    axes[0, 0].set_title("Downlink: MCS")
    axes[0, 1].set_title("Uplink: MCS")
    axes[1, 0].set_title("Downlink: MAC throughput")
    axes[1, 1].set_title("Uplink: MAC throughput")
    for ax in axes[0]:
        ax.set_ylabel("MCS")
        ax.set_ylim(-1, 30)
    for ax in axes[1]:
        ax.set_ylabel("Mbit/s")
        ax.set_xlabel("SNR (dB)")
    axes[0, 0].legend(loc="lower right")
    fig.suptitle("More noise → lower MCS → lower throughput. The downlink needs OLLA's full range "
                 "because srsUE always reports CQI 15\n(one gNB metrics line per noise level)", x=0.01, ha="left",
                 fontsize=12)
    save(fig, "t17_noise", "docs/t17_channel_noise.md (results/t17_noise/, 5G 10 MHz through GNU Radio AWGN)")


def _saturation(run):
    """Per k: total delivered rate (sum over UEs of the mean over reps) and mean ping, from saturation_sweep_5g."""
    per = defaultdict(lambda: defaultdict(list))
    for r in rows(f"results/5g_saturation/{run}/summary.csv"):
        per[int(r["k"])][int(r["ue"])].append(r)
    out = {}
    for k, ues in sorted(per.items()):
        out[k] = {
            "total": sum(statistics.mean(float(x["gnb_mbps"]) for x in rs) for rs in ues.values()),
            "ping": statistics.mean(float(x["ping_avg_ms"]) for rs in ues.values() for x in rs),
            "ue": {u: (statistics.mean(float(x["gnb_mbps"]) for x in rs),
                       statistics.mean(float(x["ping_avg_ms"]) for x in rs)) for u, rs in ues.items()},
        }
    return out


@chart
def t16_saturation():
    """T16: delivered vs offered rate and ping as UEs are added, 6 Mbit/s UDP each, 10 MHz cell."""
    dl = _saturation("equal/20261210-173940")
    ul = _saturation("equal/20261210-174444")
    fig, axes = plt.subplots(1, 2, figsize=(12, 5))
    ks = sorted(dl)
    axes[0].plot(ks, [6 * k for k in ks], linestyle="dashed", color=INK2, linewidth=1.2, label="Offered")
    axes[0].plot(ks, [dl[k]["total"] for k in ks], marker="o", color=C1, label="Delivered, downlink")
    axes[0].plot(sorted(ul), [ul[k]["total"] for k in sorted(ul)], marker="o", color=C2, label="Delivered, uplink")
    axes[0].set_xlabel("Active UEs")
    axes[0].set_ylabel("Mbit/s, all UEs")
    axes[0].set_title("Throughput")
    axes[0].legend(loc="upper left")
    axes[1].plot(ks, [dl[k]["ping"] for k in ks], marker="o", color=C1, label="Downlink load")
    axes[1].plot(sorted(ul), [ul[k]["ping"] for k in sorted(ul)], marker="o", color=C2, label="Uplink load")
    axes[1].set_yscale("log")
    axes[1].set_xlabel("Active UEs")
    axes[1].set_ylabel("Ping during the load (ms, log scale)")
    axes[1].set_title("Delay")
    axes[1].legend(loc="upper left")
    fig.suptitle("The downlink saturates between 4 and 5 UEs at ~29 Mbit/s; past that, packets wait instead of "
                 "being lost", x=0.01, ha="left", fontsize=13)
    save(fig, "t16_saturation", "results/5g_saturation/equal/ (T16, saturation_sweep_5g.sh, mean of 2 sweeps)")


@chart
def t16_priority():
    """T16: UE1's ping and rate with equal priority and with ARP 1, when the cell is full."""
    runs = [("Equal (all ARP 8)", "equal/20261210-173940", C4),
            ("UE1 ARP 1, others 8", "prio_others8/20261210-175107", C1),
            ("UE1 ARP 1, others 15", "prio_others15/20261210-175635", C3)]
    fig, axes = plt.subplots(1, 2, figsize=(14, 5.5))
    groups = ["UE1, 5 UEs", "others, 5 UEs", "UE1, 6 UEs", "others, 6 UEs"]
    pings, rates = {}, {}
    for label, run, _ in runs:
        s = _saturation(run)
        p, r = [], []
        for k in (5, 6):
            ue1 = s[k]["ue"][1]
            others = [v for u, v in s[k]["ue"].items() if u != 1]
            p += [ue1[1], statistics.mean(o[1] for o in others)]
            r += [ue1[0], statistics.mean(o[0] for o in others)]
        pings[label], rates[label] = p, r
    grouped(axes[0], groups, [x[0] for x in runs], pings, [x[2] for x in runs], fmt="{:.0f}")
    axes[0].set_yscale("log")
    axes[0].set_ylabel("Ping during the load (ms, log scale)")
    axes[0].set_title("Delay")
    grouped(axes[1], groups, [x[0] for x in runs], rates, [x[2] for x in runs])
    axes[1].set_ylabel("Mbit/s per UE (6 offered)")
    axes[1].set_title("Throughput")
    axes[1].set_ylim(0, 7.5)
    axes[0].set_ylim(10, 60000)
    axes[0].legend(loc="upper center", ncol=3, fontsize=9)
    for ax in axes:
        ax.tick_params(axis="x", labelsize=10)
    fig.suptitle("Past saturation the high-priority UE keeps its rate and ~16 ms; the others wait over a second",
                 x=0.01, ha="left", fontsize=13)
    save(fig, "t16_priority", "results/5g_saturation/{equal,prio_others8,prio_others15}/ (T16, downlink)")


@chart
def voice_jitter():
    """T18 → T34 (and the RLC queue test from T29): voice jitter next to a TCP download, mean and min–max of the runs.

    4G, 5G one flow and 5G 5QI 1 are from one PC (Ubuntu, i7-1355U); the RLC queue bar is from the Fedora PC (T29).
    The 4G run has 2 voice-with-TCP runs: the first one's iperf3 client lost its connection.
    """
    cases = [("4G\n(T18, Ubuntu PC)", "results/4g/20261213-151846", C1),
             ("5G, one QoS flow\n(T34, Ubuntu PC)", "results/t34_voice_qos/off", C2),
             ("5G, RLC queue 256 KB\n(T29, Fedora PC)", "results/rlc_queue/20261212-175431/q262144", C5),
             ("5G, voice in 5QI 1\n(T34, Ubuntu PC)", "results/t34_voice_qos/on", C3)]
    bars = []   # (label, alone runs, with-TCP runs, colour)
    for label, run, color in cases:
        try:
            v = measure(run)
        except Missing:
            if "rlc_queue" in run:   # T29 branch not merged and no ANALYSIS_REFS: leave that bar out
                continue
            raise
        bars.append((label, v[("mix_voice_alone", "jitter_ms")], v[("mix_voice_tcp", "jitter_ms")], color))
    fig, ax = plt.subplots(figsize=(11.5, 5.5))
    x = np.arange(len(bars))
    w = 0.38

    def draw(offset, idx, colors, label):
        means = [statistics.mean(b[idx]) for b in bars]
        err = [[m - min(b[idx]) for m, b in zip(means, bars)], [max(b[idx]) - m for m, b in zip(means, bars)]]
        r = ax.bar(x + offset, means, w, color=colors, edgecolor="#fcfcfb", linewidth=2, label=label,
                   yerr=err, error_kw=dict(ecolor=INK2, elinewidth=1.2, capsize=4))
        for b, m, hi in zip(r, means, err[1]):   # label above the whisker
            ax.annotate(f"{m:.1f}", (b.get_x() + b.get_width() / 2, m + hi), xytext=(0, 3),
                        textcoords="offset points", ha="center", va="bottom", fontsize=10, color=INK2)
    draw(-w / 2, 1, "#c9c8c2", "Voice alone")
    draw(w / 2, 2, [b[3] for b in bars], "Voice next to a TCP download")
    ax.set_xticks(x, [b[0] for b in bars])
    ax.tick_params(axis="x", labelsize=10)
    ax.set_ylabel("Voice jitter (ms), mean and min–max")
    # The "next to TCP" bars are coloured per case, so the legend shows them in neutral ink, not one case's colour.
    from matplotlib.patches import Patch
    ax.legend(handles=[Patch(color="#c9c8c2", label="Voice alone"),
                       Patch(color=INK2, label="Voice next to a TCP download (colour = case)")], loc="upper right")
    ax.set_title("A TCP download fills the gNB's RLC queue; voice in its own QoS flow skips it")
    save(fig, "voice_jitter", "results/4g/20261213-151846, results/t34_voice_qos/ (T34), results/rlc_queue/.../q262144 "
                              "(T29); downlink, 64 kbit/s voice, 3 runs (4G with TCP: 2). RLC bar from another PC")


@chart
def rlc_queue():
    """T29's sweep of the gNB's RLC queue for 5QI 9: throughput, delay under load, voice jitter and video loss."""
    r = sorted(rows("results/rlc_queue/20261212-175431/summary.csv"), key=lambda x: int(x["queue_bytes"]))
    labels = ["64 KB", "256 KB", "1 MB", "6.2 MB\n(srsRAN default)"]
    x = np.arange(len(r))
    parts = [("TCP download", "Mbit/s", "tcp_dl_mbps", "{:.0f}"),
             ("Ping during a TCP download", "ms", "ping_load_avg_ms", "{:.0f}"),
             ("Voice jitter next to TCP", "ms", "voice_tcp_jitter_ms", "{:.1f}"),
             ("Video (5 Mbit/s) loss next to TCP", "%", "video_tcp_loss_pct", "{:.2f}")]
    fig, axes = plt.subplots(1, 4, figsize=(16, 4.8))
    for ax, (title, unit, key, fmt) in zip(axes, parts):
        v = [float(q[key]) for q in r]
        ax.plot(x, v, marker="o", color=C5)
        ax.plot(x[1], v[1], marker="o", markersize=13, color=C5, markerfacecolor="none", markeredgewidth=2)
        for xi, vi in zip(x, v):
            ax.annotate(fmt.format(vi), (xi, vi), xytext=(-10, 10), textcoords="offset points", ha="right",
                        fontsize=10, color=INK2)
        ax.set_xticks(x, labels, fontsize=9)
        ax.set_xlabel("RLC queue limit")
        ax.set_ylabel(unit)
        ax.set_title(title, fontsize=12)
        ax.set_ylim(0, max(v) * 1.2)
    fig.suptitle("The jitter is the gNB's RLC queue: 256 KB (circled) keeps the throughput and cuts the delay; "
                 "smaller queues cost throughput, any small queue drops UDP", x=0.01, ha="left", fontsize=12)
    save(fig, "rlc_queue", "results/rlc_queue/20261212-175431 (T29, rlc_queue.sh, Fedora PC, 5G 20 MHz; "
                           "3 runs per measure.sh value, 100 pings under load)")


@chart
def t25_edge_cloud():
    """T25: page load and video start against added core delay, 4G and 5G."""
    fig, axes = plt.subplots(1, 2, figsize=(12, 5), sharex=True)
    for gen, run in (("4g", "4g_10mhz/20261213-152312"), ("5g", "5g_20mhz/20261213-153057")):
        r = rows(f"results/edge_cloud/{run}/summary.csv")
        d = [float(x["delay_ms"]) for x in r]
        label = "4G, 10 MHz" if gen == "4g" else "5G, 20 MHz"
        axes[0].plot(d, [float(x["page_ms"]) / 1000 for x in r], marker="o", color=GEN[gen], label=label)
        axes[1].plot(d, [float(x["video_start_ms"]) / 1000 for x in r], marker="o", color=GEN[gen], label=label)
    axes[0].set_title("Page load (2.1 MB)")
    axes[1].set_title("Video start (HLS)")
    for ax in axes:
        ax.set_xlabel("Delay added between the core and the server (ms)")
        ax.set_ylabel("Seconds, median of 10")
    axes[0].legend(loc="upper left")
    fig.suptitle("Edge vs cloud: +100 ms of delay makes the page 3–4× slower on both 4G and 5G", x=0.01,
                 ha="left", fontsize=13)
    save(fig, "t25_edge_cloud", "results/edge_cloud/{4g_10mhz/20261213-152312,5g_20mhz/20261213-153057} (T25, "
                                "Ubuntu PC, one session, tc netem on the core interface)")


@chart
def t26_slices():
    """T26: two UEs on two slices, alone and together."""
    v = defaultdict(list)
    for r in rows("results/slices/20261211-170423/summary.csv"):
        if r["metric"] == "mbps":
            v[(r["test"], r["ue"], r["dir"])].append(float(r["value"]))
    m = {k: statistics.mean(x) for k, x in v.items()}
    groups = ["Alone", "Both busy"]
    fig, axes = plt.subplots(1, 2, figsize=(12, 5), sharey=True)
    for ax, d, title in zip(axes, ("dl", "ul"), ("Downlink", "Uplink")):
        grouped(ax, groups, ["UE1, slice 1 (eMBB, no cap)", "UE2, slice 2 (IoT, 5 Mbit/s)"],
                {"UE1, slice 1 (eMBB, no cap)": [m[("alone", "ue1", d)], m[("both", "ue1", d)]],
                 "UE2, slice 2 (IoT, 5 Mbit/s)": [m[("alone", "ue2", d)], m[("both", "ue2", d)]]}, [C1, C3])
        ax.set_title(f"TCP {title}")
    axes[0].set_ylabel("Mbit/s")
    axes[0].legend(loc="upper right", fontsize=10)
    fig.suptitle("Slice 2 is held at its rate; slice 1 gets the rest of the cell", x=0.01, ha="left",
                 fontsize=13)
    save(fig, "t26_slices", "results/slices/20261211-170423 (T26, 10 MHz cell, mean of 2 runs)")


@chart
def t22_cu_du():
    """T22: one gNB against CU + DU over F1."""
    r = {(x["test"], x["metric"]): x for x in rows("results/cu_du_split/20261212-124600/summary.csv")}
    cols = (("One gnb", "gnb"), ("srscu + srsdu", "split"))

    def v(keys):
        return {n: [float(r[k][c]) for k in keys] for n, c in cols}
    fig = panels("CU/DU split over F1: same service, ~12% more CPU", [n for n, _ in cols], [C2, C5], [
        ("TCP", "Mbit/s", ["Downlink", "Uplink"], v([("tcp_dl", "mbps"), ("tcp_ul", "mbps")])),
        ("Ping", "ms", ["Average"], v([("ping", "rtt_avg_ms")])),
        ("Base station CPU", "% of one core", ["Downlink test", "Uplink test"],
         v([("tcp_dl", "cpu_ran_pct"), ("tcp_ul", "cpu_ran_pct")]))], fmt="{:.0f}")
    save(fig, "t22_cu_du", "results/cu_du_split/20261212-124600 (T22, Mac VM)")


@chart
def t29_free5gc():
    """T29: Open5GS against free5GC with the same RAN: data plane and registration time."""
    o = measure("results/5g/20261212-172429")
    f = measure("results/5g_free5gc/20261212-173522")
    names = ["Open5GS 2.8", "free5GC 4.3"]

    def v(keys):
        return {n: [mean(m, *k) for k in keys] for n, m in zip(names, (o, f))}
    # Core time per registration (analysis/t29_signalling.py). Fedora: one cold capture per core (T29's, in
    # captures/5g/; values from docs/t29_free5gc.md). Ubuntu: 1 cold + 4 warm registrations per core, one session.
    sig = defaultdict(list)
    for r in rows("results/t29_signalling/ubuntu/summary.csv"):
        sig[(r["core"], r["state"])].append(float(r["core_ms"]))
    cores = ("open5gs", "free5gc")
    signalling = {n: [fed, sig[(c, "cold")][0], statistics.mean(sig[(c, "warm")])]
                  for n, c, fed in zip(names, cores, (38.6, 161.7))}
    fig = panels("Two 5G cores, same RAN: the same data plane; free5GC's signalling takes 4–9× longer on a cold "
                 "start, ~2.3× warm", names, [C2, C3], [
        ("TCP", "Mbit/s", ["Downlink", "Uplink"], v([("tcp_dl", "mbps"), ("tcp_ul", "mbps")])),
        ("Delay", "ms", ["Ping", "Voice jitter\nnext to TCP"], v([("ping", "rtt_avg_ms"), ("mix_voice_tcp", "jitter_ms")])),
        ("Time in the core per registration", "ms",
         ["Cold\n(Fedora)", "Cold\n(Ubuntu)", "Warm\n(Ubuntu, mean of 4)"], signalling)], fmt="{:.0f}")
    save(fig, "t29_free5gc", "data plane: results/5g/20261212-172429, results/5g_free5gc/20261212-173522 (Fedora PC); "
                             "signalling: captures/5g/ (Fedora), results/t29_signalling/ubuntu/ (analysis/t29_signalling.py)")


# Environments: the same measure.sh baseline (4G, srsEPC, 10 MHz, 3 x 20 s) on each team PC. The Fedora runs
# are the ones ESTADO_DO_PROJETO.md labels balanced (191751) and powersave (191050).
ENVS_4G = [("Mac (Apple Silicon),\nUbuntu VM (Lima)", "results/4g/20261127-165615"),
           ("Ubuntu 24.04, native,\ni7-1355U", "results/4g/20261202-172419"),
           ("Ubuntu, Docker setup,\nCore Ultra 7 255H", "results/4g/20261207-183021"),
           ("Fedora 42, native,\ni7-12700H", "results/4g/20261209-191751"),
           ("Fedora 42, i7-12700H,\npowersave profile", "results/4g/20261209-191050")]


@chart
def reproducibility():
    """The same 4G baseline on every team PC: TCP throughput."""
    v = {"TCP downlink": [], "TCP uplink": []}
    for _, run in ENVS_4G:
        m = measure(run)
        v["TCP downlink"].append(mean(m, "tcp_dl", "mbps"))
        v["TCP uplink"].append(mean(m, "tcp_ul", "mbps"))
    fig, ax = plt.subplots(figsize=(12, 5.5))
    grouped(ax, [e[0] for e in ENVS_4G], list(v), v, [C1, C3])
    ax.tick_params(axis="x", labelsize=10)
    ax.set_ylabel("Mbit/s, mean of 3 runs")
    ax.legend(loc="upper right", fontsize=10)
    ax.set_title("4G on four team PCs: the same result; only a power-saving CPU profile breaks it")
    save(fig, "reproducibility", "results/4g/ (measure.sh baseline, 4G 10 MHz srsEPC, 3 x 20 s TCP; machine in "
                                 "each run's meta.txt)")


# --- Backup slides -----------------------------------------------------------------------------------------------

@chart
def t20_web():
    """T20: page load and video start on 4G and 5G."""
    nets = [("4G, 10 MHz", "4g_10mhz/20261210-132746", C1), ("5G, 10 MHz", "5g_10mhz/20261210-132357", C3),
            ("5G, 20 MHz", "5g_20mhz/20261210-132230", C2)]
    vals = {}
    for label, run, _ in nets:
        m = {r["metric"]: float(r["value"]) for r in rows(f"results/web/{run}/summary.csv")}
        vals[label] = [m["page_ms_median"], m["video_start_ms_median"]]
    fig, ax = plt.subplots(figsize=(9, 5))
    grouped(ax, ["Page load (2.1 MB)", "Video start"], [n[0] for n in nets], vals, [n[2] for n in nets],
            fmt="{:.0f}")
    ax.set_ylabel("ms, median of 10")
    ax.legend(loc="upper right")
    ax.set_title("At the same bandwidth 4G and 5G load a page equally fast")
    save(fig, "t20_web", "results/web/ (T20, Mac VM)")


@chart
def t18_cpu():
    """T18: CPU per process during the TCP test, 4G and 5G."""
    v4 = measure("results/4g/20261210-111629")
    v5 = measure("results/5g/20261210-112740")

    def kind(v, proc):
        return statistics.mean(x for (t, m), xs in v.items() if t.startswith("tcp_") and m == f"cpu_{proc}_pct"
                               for x in xs)
    groups = ["Base station\n(srsenb / gnb)", "UE (srsue)", "Core user plane\n(srsepc / UPF)"]
    vals = {"4G, 10 MHz": [kind(v4, "srsenb"), kind(v4, "srsue"), kind(v4, "srsepc")],
            "5G, 20 MHz": [kind(v5, "gnb"), kind(v5, "srsue"), kind(v5, "open5gs-upfd")]}
    fig, ax = plt.subplots(figsize=(10, 5))
    grouped(ax, groups, list(vals), vals, [GEN["4g"], GEN["5g"]], fmt="{:.0f}")
    ax.set_ylabel("% of one core, TCP test")
    ax.legend(loc="upper right")
    ax.set_title("The software radio uses the CPU; the core is almost idle")
    save(fig, "t18_cpu", "results/4g/20261210-111629, results/5g/20261210-112740 (T18, Fedora PC, 20 threads)")


@chart
def t24_gain_sweep():
    """T24: 4G throughput against the UE's tx_gain (no effect)."""
    r = rows("results/4g_gain_sweep/20261209-164731/summary.csv")
    g = [float(x["tx_gain"]) for x in r]
    fig, ax = plt.subplots(figsize=(9, 5))
    ax.plot(g, [float(x["tcp_dl_mbps"]) for x in r], marker="o", color=C1, label="TCP downlink")
    ax.plot(g, [float(x["tcp_ul_mbps"]) for x in r], marker="o", color=C3, label="TCP uplink")
    ax.set_ylim(0, 40)
    ax.set_xlabel("UE tx_gain (dB)")
    ax.set_ylabel("Mbit/s")
    ax.legend(loc="lower right")
    ax.set_title("4G: the gains change nothing over ZMQ")
    save(fig, "t24_gain_sweep", "results/4g_gain_sweep/20261209-164731 (T24)")


@chart
def t10_uplink_gain():
    """T10 fix: 5G uplink against srsUE's tx_gain (the gNB's ZMQ radio ignores its own gains)."""
    # From docs/5g_uplink_gain.md (gNB metrics and iperf3 read per setting).
    gain = [50, 20, 10, 5, 1]
    sinr = [0.6, 3.7, 12.0, 26.1, 42.6]
    tcp = [8.6, 11.5, 20.6, 44.3, 45.2]
    fig, axes = plt.subplots(1, 2, figsize=(12, 5), sharex=True)
    axes[0].plot(gain, sinr, marker="o", color=C2)
    axes[0].set_ylabel("Uplink SINR at the gNB (dB)")
    axes[0].set_title("Signal quality")
    axes[1].plot(gain, tcp, marker="o", color=C2)
    axes[1].set_ylabel("TCP uplink (Mbit/s)")
    axes[1].set_title("Throughput")
    for ax in axes:
        ax.set_xlabel("srsUE tx_gain (dB)")
        ax.invert_xaxis()
    fig.suptitle("5G uplink: a too-strong UE signal clipped at the gNB; tx_gain 1 gives 5× the throughput",
                 x=0.01, ha="left", fontsize=13)
    save(fig, "t10_uplink_gain", "docs/5g_uplink_gain.md (T10, values read from gNB metrics and iperf3)")


@chart
def t21_qos_cap():
    """T21: AMBR alone does nothing; tc on ogstun enforces the cap."""
    cases = [("No cap", "none/20261210-113419"), ("AMBR 10\n(Open5GS only)", "ambr10_only/20261210-112929"),
             ("tc 10 Mbit/s", "tc10/20261210-113050"), ("tc 5 Mbit/s", "tc5/20261210-113210")]
    vals = {"TCP downlink": [], "TCP uplink": []}
    for _, run in cases:
        m = measure(f"results/5g_qos_cap/{run}")
        vals["TCP downlink"].append(mean(m, "tcp_dl", "mbps"))
        vals["TCP uplink"].append(mean(m, "tcp_ul", "mbps"))
    fig, ax = plt.subplots(figsize=(10, 5))
    grouped(ax, [c[0] for c in cases], list(vals), vals, [C1, C3])
    ax.set_ylabel("Mbit/s")
    ax.legend(loc="upper right")
    ax.set_title("The AMBR is signalled but not enforced; tc on ogstun holds the cap")
    save(fig, "t21_qos_cap", "results/5g_qos_cap/ (T21, Mac VM, 5G 20 MHz)")


@chart
def t19_core_4g():
    """T19: 4G on srsEPC and on Open5GS, same PC."""
    a = measure("results/4g/20261207-183021")
    b = measure("results/4g_open5gs/20261210-111419")
    names = ["srsEPC", "Open5GS (EPC)"]

    def v(keys):
        return {n: [mean(m, *k) for k in keys] for n, m in zip(names, (a, b))}
    fig = panels("4G on two cores: within run-to-run noise", names, [C1, C3], [
        ("TCP", "Mbit/s", ["Downlink", "Uplink"], v([("tcp_dl", "mbps"), ("tcp_ul", "mbps")])),
        ("Ping", "ms", ["Average"], v([("ping", "rtt_avg_ms")]))])
    save(fig, "t19_core_4g", "results/4g/20261207-183021, results/4g_open5gs/20261210-111419 (T19, same PC)")


@chart
def t35_soak():
    """T35: ping to each UE's gateway every minute of the 30-minute soak, with the UE killed on purpose, the
    watchdog's restart, and the slow minutes after each RAN start."""
    from datetime import datetime
    run = "results/always_on/20261216-184001"
    r = rows(f"{run}/samples.csv")
    t0 = datetime.fromisoformat(r[0]["time"])

    def minute(ts):
        return (datetime.fromisoformat(ts) - t0).total_seconds() / 60
    ev = [line.split(maxsplit=2) for line in read(f"{run}/events.log").splitlines() if line.strip()]
    first_fail = next(minute(e[0]) for e in ev if e[1] == "CHECK_FAIL" and "srsue" in e[2])
    restart = next(minute(e[0]) for e in ev if e[1] == "RESTART_RAN")
    ran_up = next(minute(e[0]) for e in ev if e[1] == "RAN_UP")

    fig, ax = plt.subplots(figsize=(12, 4.8))
    ax.axvspan(first_fail - 10 / 60, ran_up, color=C2, alpha=0.13, lw=0)       # the UE was killed ~10 s before
    ax.axvspan(ran_up, ran_up + 3.3, color=C4, alpha=0.13, lw=0)
    ax.axvspan(-0.3, 0.5, color=C4, alpha=0.13, lw=0)
    for ue, color in (("1", C1), ("2", C3)):
        # A minute with no reply is a gap in the line (NaN), marked with an x at the bottom.
        pts = [(minute(x["time"]), float(x["rtt_ms"]) if x["rtt_ms"] else np.nan) for x in r
               if x["ue"] == ue and x["target"] == "gateway"]
        ax.plot(*zip(*pts), marker="o", ms=4, color=color, lw=1.6,
                label=f"UE{ue}, slice {ue}" + (" (5 Mbit/s cap)" if ue == "2" else ""))
        lost = [minute(x["time"]) for x in r if x["ue"] == ue and x["target"] == "gateway" and not x["rtt_ms"]]
        ax.plot(lost, [22] * len(lost), "x", ms=8, mew=2, color=color)
    ax.set_yscale("log")
    ax.set_ylim(18, 3000)
    ax.set_yticks([20, 50, 100, 200, 500, 1000, 2000], ["20", "50", "100", "200", "500", "1000", "2000"])
    ax.set_xlim(-0.5, minute(r[-1]["time"]) + 0.5)
    ax.set_xlabel("Minutes into the soak test (16 Dec 2026, from 18:40)")
    ax.set_ylabel("Ping to the gateway (ms, log scale)")
    ax.text(first_fail - 0.1, 2300, "UE killed\non purpose", color=INK2, fontsize=10, ha="right", va="top")
    ax.text((first_fail + ran_up) / 2, 27, f"no reply:\nRAN restart\n({(ran_up - first_fail) * 60 + 10:.0f} s)",
            color=INK2, fontsize=9, ha="center", va="bottom")
    ax.text(ran_up + 0.85, 600, "backlog after\nthe RAN start", color=INK2, fontsize=10, ha="center", va="top")
    ax.text(0.6, 2300, "after\nstart", color=INK2, fontsize=10, ha="left", va="top")
    ax.legend(loc="center right")
    ax.set_title("30 minutes, one crash: the watchdog restarted the RAN by itself; ~47 ms when settled")
    save(fig, "t35_soak", f"{run} (T35, Ubuntu PC; ping every minute, 10 pings, average)")


def main(names):
    todo = names or list(CHARTS)
    for name in todo:
        if name not in CHARTS:
            sys.exit(f"Unknown chart {name}; one of: {' '.join(CHARTS)}")
        try:
            CHARTS[name]()
            print(f"ok       {name}")
        except Missing as e:
            print(f"skipped  {name}: no {e} (merge its branch, or set ANALYSIS_REFS)")


if __name__ == "__main__":
    main(sys.argv[1:])
