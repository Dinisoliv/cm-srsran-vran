"""Shared helpers for the T30 charts: reading results/, the chart style, saving.

Data comes from the files the measurement scripts wrote under results/. A few numbers exist only in a doc
(they were read off logs by hand); those charts say so in their source line.

ANALYSIS_REFS="origin/T29-free5gc" makes missing files fall back to `git show <ref>:<path>`, so a chart can be
drawn from a branch that is not merged yet. Without it, a chart whose data is missing is skipped.
"""
import csv
import io
import os
import re
import statistics
import subprocess
from collections import defaultdict

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(REPO, "analysis", "charts")
REFS = os.environ.get("ANALYSIS_REFS", "").split()

# Reference palette of the dataviz method (light mode, categorical order, validated). Colours follow the entity:
# 4G is always slot 1, 5G slot 2; other comparisons use the next slots in order.
C1, C2, C3, C4, C5 = "#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#6250d6"
GEN = {"4g": C1, "5g": C2}
SURFACE, INK, INK2, GRID = "#fcfcfb", "#0b0b0b", "#52514e", "#e4e3df"

plt.rcParams.update({
    "figure.facecolor": SURFACE, "axes.facecolor": SURFACE, "savefig.facecolor": SURFACE,
    "font.size": 12, "axes.titlesize": 14, "axes.titleweight": "bold", "axes.titlelocation": "left",
    "axes.labelcolor": INK2, "axes.edgecolor": GRID, "axes.spines.top": False, "axes.spines.right": False,
    "xtick.color": INK2, "ytick.color": INK2, "text.color": INK,
    "axes.grid": True, "axes.grid.axis": "y", "grid.color": GRID, "grid.linewidth": 0.8,
    "axes.axisbelow": True, "legend.frameon": False, "lines.linewidth": 2, "lines.markersize": 8,
})


class Missing(Exception):
    """Data for a chart is not in this checkout."""


def read(path):
    """Text of a repo-relative file; falls back to the refs in ANALYSIS_REFS."""
    full = os.path.join(REPO, path)
    if os.path.exists(full):
        return open(full).read()
    for ref in REFS:
        r = subprocess.run(["git", "-C", REPO, "show", f"{ref}:{path}"], capture_output=True, text=True)
        if r.returncode == 0:
            return r.stdout
    raise Missing(path)


def rows(path):
    return list(csv.DictReader(io.StringIO(read(path))))


def measure(run_dir):
    """measure.sh's summary.csv (test, rep, metric, value) as {(test, metric): [values]}."""
    vals = defaultdict(list)
    for r in rows(f"{run_dir}/summary.csv"):
        try:
            vals[(r["test"], r["metric"])].append(float(r["value"]))
        except ValueError:
            pass
    return vals


def mean(vals, test, metric):
    v = vals.get((test, metric))
    if not v:
        raise Missing(f"{test}/{metric}")
    return statistics.mean(v)


def meta(run_dir):
    """meta.txt as a dict (key=value pairs, several per line)."""
    text = read(f"{run_dir}/meta.txt")
    out = {}
    for m in re.finditer(r'(\w+)=("[^"]*"|\S+)', text):
        out[m.group(1)] = m.group(2).strip('"')
    cpu = re.search(r"cpu_model=(.*)$", text, re.M)   # the model name has spaces and ends the line
    if cpu:
        out["cpu_model"] = cpu.group(1).strip()
    return out


def bar_labels(ax, bars, fmt="{:.1f}", size=10):
    """Value labels on the bars, in text ink (never the series colour)."""
    for b in bars:
        h = b.get_height()
        ax.annotate(fmt.format(h), (b.get_x() + b.get_width() / 2, h), xytext=(0, 3), textcoords="offset points",
                    ha="center", va="bottom", fontsize=size, color=INK2)


def save(fig, name, source):
    """Save charts/<name>.png with the data source in small print under the plot."""
    os.makedirs(OUT, exist_ok=True)
    fig.text(0.01, 0.01, f"Data: {source}", fontsize=8, color=INK2, ha="left", va="bottom")
    fig.tight_layout(rect=(0, 0.04, 1, 1))
    fig.savefig(os.path.join(OUT, f"{name}.png"), dpi=200)
    plt.close(fig)
