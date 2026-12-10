#!/usr/bin/env bash
# T24: does the 4G link lose quality from high ZMQ gains, like the 5G uplink did (docs/5g_uplink_gain.md)?
# For each gain G: start 4G with the eNB and UE tx_gain both set to G, measure ping and TCP both ways,
# and read the eNB's per-UE radio metrics (UL SNR and MCS, DL CQI and MCS) from its JSON report.
# The UL test shows the effect of the UE's gain, the DL test the effect of the eNB's gain.
#
# Usage: ./scripts/gain_sweep_4g.sh [G ...]     default gains: 80 50 30 10 1   (80 = config/4g today)
# Output: results/4g_gain_sweep/<timestamp>/tx<G>/ (measure.sh files and enb_report.json), and
#         results/4g_gain_sweep/<timestamp>/summary.csv with one row per gain.
# Env: DURATION (s per iperf3 run, default 15), REPS (runs per direction, default 2).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GAINS=("$@"); [ ${#GAINS[@]} -gt 0 ] || GAINS=(80 50 30 10 1)
SWEEP="$REPO_DIR/results/4g_gain_sweep/$(date +%Y%m%d-%H%M%S)"
RUN_DIR="${RUN_DIR:-/tmp/srsran-4g}"
REPORT="$RUN_DIR/enb_report.json"
export DURATION="${DURATION:-15}" REPS="${REPS:-2}" PING_COUNT="${PING_COUNT:-50}" TESTS="ping tcp"

sudo -v
mkdir -p "$SWEEP"
for g in "${GAINS[@]}"; do
  echo "=== tx_gain $g (eNB and UE)"
  out="$SWEEP/tx$g"
  sudo rm -f "$REPORT"
  # CORE=srsepc: the sweep compares against the srsEPC baselines, so an exported CORE must not change it.
  if CORE=srsepc ENB_ARGS="--rf.tx_gain=$g --expert.report_json_enable=true --expert.report_json_filename=$REPORT" \
     UE_ARGS="--rf.tx_gain=$g" "$REPO_DIR/scripts/start_4g.sh"; then
    sleep 3
    CORE=srsepc OUT="$out" "$REPO_DIR/scripts/measure.sh" "4g_gain_tx$g" || echo "measure.sh failed for gain $g" >&2
  else
    echo "No attach with gain $g" >&2
    mkdir -p "$out"
  fi
  "$REPO_DIR/scripts/stop_4g.sh"
  sudo cat "$REPORT" > "$out/enb_report.json" 2>/dev/null || true
  sleep 3
done

# One row per gain: median radio metrics while data was flowing, and mean TCP rate.
python3 - "$SWEEP" <<'EOF'
import csv, glob, json, os, statistics, sys
sweep = sys.argv[1]

def objects(path):  # the report is a stream of JSON objects
    text, dec, i = open(path).read(), json.JSONDecoder(), 0
    while True:
        while i < len(text) and text[i] not in "{[":
            i += 1
        if i >= len(text):
            return
        obj, i = dec.raw_decode(text, i)
        yield obj

def ues(o):  # every dict with a ue_rnti, wherever it sits in the report
    if isinstance(o, dict):
        if "ue_rnti" in o:
            yield o
        for v in o.values():
            yield from ues(v)
    elif isinstance(o, list):
        for v in o:
            yield from ues(v)

med = lambda xs: f"{statistics.median(xs):.1f}" if xs else ""
rows = []
for d in sorted(glob.glob(os.path.join(sweep, "tx*")), key=lambda p: -float(os.path.basename(p)[2:])):
    ul = {"ul_snr": [], "ul_mcs": [], "ul_pusch_rssi": [], "ul_bitrate": []}
    dl = {"dl_cqi": [], "dl_mcs": [], "dl_bitrate": []}
    rep = os.path.join(d, "enb_report.json")
    if os.path.exists(rep) and os.path.getsize(rep):
        for ue in (u for o in objects(rep) for u in ues(o)):
            if ue.get("ul_bitrate", 0) > 1e6:   # UE sending: UL test
                for k in ul:
                    if k in ue: ul[k].append(ue[k])
            if ue.get("dl_bitrate", 0) > 1e6:   # eNB sending: DL test
                for k in dl:
                    if k in ue: dl[k].append(ue[k])
    tcp = {}
    for direction in ("dl", "ul"):
        rates = []
        for p in glob.glob(os.path.join(d, f"iperf_tcp_{direction}_*.json")):
            try:
                rates.append(json.load(open(p))["end"]["sum_received"]["bits_per_second"] / 1e6)
            except Exception:
                pass
        tcp[direction] = f"{statistics.mean(rates):.1f}" if rates else ""
    rows.append({
        "tx_gain": os.path.basename(d)[2:],
        "ul_snr_db": med(ul["ul_snr"]), "ul_mcs": med(ul["ul_mcs"]), "ul_pusch_rssi": med(ul["ul_pusch_rssi"]),
        "ul_mac_mbps": med([x / 1e6 for x in ul["ul_bitrate"]]), "tcp_ul_mbps": tcp["ul"],
        "dl_cqi": med(dl["dl_cqi"]), "dl_mcs": med(dl["dl_mcs"]),
        "dl_mac_mbps": med([x / 1e6 for x in dl["dl_bitrate"]]), "tcp_dl_mbps": tcp["dl"],
    })
with open(os.path.join(sweep, "summary.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]))
    w.writeheader(); w.writerows(rows)
cols = list(rows[0])
print("  ".join(f"{c:>13}" for c in cols))
for r in rows:
    print("  ".join(f"{r[c]:>13}" for c in cols))
EOF
echo "Results: $SWEEP"
