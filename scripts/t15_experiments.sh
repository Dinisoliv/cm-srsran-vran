#!/usr/bin/env bash
# T15: radio parameter experiments. Each run starts 4G or 5G with one setting changed, measures ping and
# TCP both ways (measure.sh), saves the radio metrics (MCS, CQI, SNR, MAC rate), and stops the network.
#
# Usage: ./scripts/t15_experiments.sh [RUN ...]       no RUN: all runs below, in order
#        ./scripts/t15_experiments.sh --list           show the runs
# Output: results/t15/<timestamp>/<run>/ (measure.sh files, radio metrics), and
#         results/t15/<timestamp>/summary.csv with one row per run.
# Env: DURATION (s per iperf3 run, default 15), REPS (runs per direction, default 2), PING_COUNT (default 50).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# 5G at 10 MHz needs an 11.52 MHz sample rate on both sides (at 23.04 MHz srsUE cannot decode the MIB)
# and CORESET#0 index 6 (index 12 in gnb.yaml does not fit 10 MHz).
G10="ru_sdr --srate 11.52 --device_args tx_port=tcp://127.0.0.1:2000,rx_port=tcp://127.0.0.1:2001,base_srate=11.52e6 cell_cfg --channel_bandwidth_MHz 10 pdcch common --coreset0_index 6"
U10="--rat.nr.nof_prb=52 --rat.nr.max_nof_prb=52 --rf.srate=11.52e6 --rf.device_args=tx_port=tcp://127.0.0.1:2001,rx_port=tcp://127.0.0.1:2000,base_srate=11.52e6"
SIB64=/tmp/srsran-4g-sib_64qam.conf   # sib.conf with 64-QAM uplink on, written below

# name | generation | bandwidth MHz | max MCS | RAN (eNB or gNB) options | UE options
RUNS=(
  "4g_bw5|4g|5|28|--enb.n_prb=25|"
  "4g_bw10|4g|10|28||"
  "4g_bw20|4g|20|28|--enb.n_prb=100|"
  "4g_mcs20|4g|10|20|--scheduler.pdsch_max_mcs=20 --scheduler.pusch_max_mcs=20|"
  "4g_mcs10|4g|10|10|--scheduler.pdsch_max_mcs=10 --scheduler.pusch_max_mcs=10|"
  "4g_mcs5|4g|10|5|--scheduler.pdsch_max_mcs=5 --scheduler.pusch_max_mcs=5|"
  "4g_ul64qam|4g|10|28|--enb_files.sib_config=$SIB64|--rrc.ue_category=5"
  "5g_bw10|5g|10|28|$G10|$U10"
  "5g_bw20|5g|20|28||"
  "5g_mcs20|5g|10|20|$G10 pdsch --max_ue_mcs 20 pusch --max_ue_mcs 20|$U10"
  "5g_mcs10|5g|10|10|$G10 pdsch --max_ue_mcs 10 pusch --max_ue_mcs 10|$U10"
  "5g_mcs5|5g|10|5|$G10 pdsch --max_ue_mcs 5 pusch --max_ue_mcs 5|$U10"
  "5g_qam256|5g|10|28|$G10 pdsch --mcs_table qam256|$U10"
)

if [ "${1:-}" = --list ]; then
  printf '%s\n' "${RUNS[@]}" | cut -d'|' -f1-4 | column -t -s'|' -N run,gen,bw_mhz,max_mcs
  exit 0
fi
selected=("$@")
want() { [ ${#selected[@]} -eq 0 ] && return 0; local s; for s in "${selected[@]}"; do [ "$s" = "$1" ] && return 0; done; return 1; }

export DURATION="${DURATION:-15}" REPS="${REPS:-2}" PING_COUNT="${PING_COUNT:-50}" TESTS="ping tcp"
OUT_ROOT="$REPO_DIR/results/t15/$(date +%Y%m%d-%H%M%S)"

# The whole set takes ~30 min: keep sudo's cached password alive so no run stops at a prompt.
sudo -v
( while sleep 60; do sudo -n true; done ) & KEEPALIVE=$!
trap 'kill $KEEPALIVE 2>/dev/null' EXIT

sed 's/enable_64_qam = false;/enable_64_qam = true;/' "$REPO_DIR/config/4g/sib.conf" > "$SIB64"
grep -q 'enable_64_qam = true;' "$SIB64" || { echo "Could not turn on 64-QAM in a copy of sib.conf" >&2; exit 1; }

"$REPO_DIR/scripts/stop_4g.sh" >/dev/null; "$REPO_DIR/scripts/stop_5g.sh" >/dev/null
mkdir -p "$OUT_ROOT"
for entry in "${RUNS[@]}"; do
  IFS='|' read -r name gen bw mcs ran_args ue_args <<< "$entry"
  want "$name" || continue
  out="$OUT_ROOT/$name"; mkdir -p "$out"
  echo "bw_mhz=$bw max_mcs=$mcs ran_args=$ran_args ue_args=$ue_args" > "$out/setting.txt"
  echo "=== $name ($gen, $bw MHz, max MCS $mcs)"
  if [ "$gen" = 4g ]; then
    report=/tmp/srsran-4g/enb_report.json; sudo rm -f "$report"
    # CORE=srsepc: T15's 4G runs are on srsEPC (SERVER_IP below), so an exported CORE must not change them.
    if CORE=srsepc ENB_ARGS="$ran_args --expert.report_json_enable=true --expert.report_json_filename=$report" UE_ARGS="$ue_args" \
       "$REPO_DIR/scripts/start_4g.sh"; then
      sleep 3
      OUT="$out" SERVER_IP=172.16.0.1 "$REPO_DIR/scripts/measure.sh" "t15_$name" || echo "measure.sh failed for $name" >&2
    else
      echo "$name: no attach" | tee "$out/FAILED" >&2
    fi
    "$REPO_DIR/scripts/stop_4g.sh"
    sudo cat "$report" > "$out/enb_report.json" 2>/dev/null || true
    cp /tmp/srsran-4g/ue.out "$out/ue.out" 2>/dev/null || true
  else
    if GNB_ARGS="$ran_args" UE_ARGS="$ue_args" "$REPO_DIR/scripts/start_5g.sh"; then
      sleep 3
      OUT="$out" SERVER_IP=10.45.0.1 "$REPO_DIR/scripts/measure.sh" "t15_$name" || echo "measure.sh failed for $name" >&2
    else
      echo "$name: no PDU session" | tee "$out/FAILED" >&2
    fi
    "$REPO_DIR/scripts/stop_5g.sh"   # also after a failed start, which leaves gnb and srsue running
    cp /tmp/srsran-5g/gnb.out "$out/gnb.out" 2>/dev/null || true
    cp /tmp/srsran-5g/ue.out "$out/ue.out" 2>/dev/null || true
  fi
  sleep 3
done

# One row per run: ping, TCP, and median radio metrics while data was flowing in that direction.
python3 - "$OUT_ROOT" <<'EOF'
import csv, glob, json, os, re, statistics, sys
root = sys.argv[1]

def num(v):  # gNB table values: 29M, 752k, 42.6, ovl, n/a
    m = re.fullmatch(r"(-?[\d.]+)([kMG]?)", v)
    return float(m.group(1)) * {"": 1, "k": 1e3, "M": 1e6, "G": 1e9}[m.group(2)] if m else None

def radio_5g(path):  # per-UE rows of the gNB stdout table: "pci rnti | DL ... | UL ..."
    dl, ul = [], []
    for line in open(path, errors="replace"):
        parts = line.split("|")
        if len(parts) != 3 or not re.match(r"^\s*\d+\s+\d+\s*$", parts[0]):
            continue
        d, u = parts[1].split(), parts[2].split()
        if len(d) < 8 or len(u) < 9:
            continue
        # DL: cqi ri mcs brate ok nok % dl_bs     UL: pusch rsrp ri mcs brate ok nok % bsr ta phr
        drate, urate = num(d[3]) or 0, num(u[4]) or 0
        # A sample belongs to the test running then: the direction carrying most data (the other one has TCP ACKs).
        if drate > 1e6 and drate > urate:
            dl.append({"cqi": num(d[0]), "mcs": num(d[2]), "mac": num(d[3]) / 1e6})
        if urate > 1e6 and urate > drate:
            ul.append({"snr": num(u[0]), "mcs": num(u[3]), "mac": num(u[4]) / 1e6, "rsrp": u[1]})
    return dl, ul

def radio_4g(path):  # eNB JSON report: a stream of objects with per-UE metrics
    text, dec, i, dl, ul = open(path).read(), json.JSONDecoder(), 0, [], []
    while True:
        while i < len(text) and text[i] != "{":
            i += 1
        if i >= len(text):
            break
        obj, i = dec.raw_decode(text, i)
        for cell in obj.get("cell_list", []):
            for ue in cell.get("cell_container", {}).get("ue_list", []):
                ue = ue.get("ue_container", ue)
                drate, urate = ue.get("dl_bitrate", 0), ue.get("ul_bitrate", 0)
                if drate > 1e6 and drate > urate:
                    dl.append({"cqi": ue.get("dl_cqi"), "mcs": ue.get("dl_mcs"), "mac": ue["dl_bitrate"] / 1e6})
                if urate > 1e6 and urate > drate:
                    ul.append({"snr": ue.get("ul_snr"), "mcs": ue.get("ul_mcs"), "mac": ue["ul_bitrate"] / 1e6,
                               "rsrp": f'{ue.get("ul_pusch_rssi", float("nan")):.1f}'})
    return dl, ul

def med(rows, key):
    xs = [r[key] for r in rows if isinstance(r.get(key), (int, float))]
    return f"{statistics.median(xs):.1f}" if xs else ""

rows = []
for d in sorted(glob.glob(os.path.join(root, "*", "")), key=lambda d: os.path.getmtime(os.path.join(d, "setting.txt"))):
    name = os.path.basename(os.path.normpath(d))
    setting = dict(kv.split("=", 1) for kv in open(os.path.join(d, "setting.txt")).read().split()[:2])
    row = {"run": name, "gen": name[:2], "bw_mhz": setting["bw_mhz"], "max_mcs": setting["max_mcs"],
           "status": "failed" if os.path.exists(os.path.join(d, "FAILED")) else "ok"}
    ping = open(os.path.join(d, "ping.txt")).read() if os.path.exists(os.path.join(d, "ping.txt")) else ""
    m = re.search(r"= [\d.]+/([\d.]+)/", ping)
    row["ping_avg_ms"] = m.group(1) if m else ""
    for direction in ("dl", "ul"):
        rates, retr = [], []
        for p in glob.glob(os.path.join(d, f"iperf_tcp_{direction}_*.json")):
            try:
                end = json.load(open(p))["end"]
                rates.append(end["sum_received"]["bits_per_second"] / 1e6)
                retr.append(end["sum_sent"].get("retransmits", 0))
            except Exception:
                pass
        row[f"tcp_{direction}_mbps"] = f"{statistics.mean(rates):.1f}" if rates else ""
        row[f"tcp_{direction}_retr"] = f"{statistics.mean(retr):.0f}" if retr else ""
    dl, ul = [], []
    if os.path.exists(os.path.join(d, "enb_report.json")):
        dl, ul = radio_4g(os.path.join(d, "enb_report.json"))
    elif os.path.exists(os.path.join(d, "gnb.out")):
        dl, ul = radio_5g(os.path.join(d, "gnb.out"))
    row.update({"dl_cqi": med(dl, "cqi"), "dl_mcs": med(dl, "mcs"), "dl_mac_mbps": med(dl, "mac"),
                "ul_snr_db": med(ul, "snr"), "ul_mcs": med(ul, "mcs"), "ul_mac_mbps": med(ul, "mac"),
                "ul_level": max(set(r["rsrp"] for r in ul), key=[r["rsrp"] for r in ul].count) if ul else ""})
    rows.append(row)
if not rows:
    sys.exit("no runs")
with open(os.path.join(root, "summary.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
    w.writeheader(); w.writerows(rows)
cols = ["run", "status", "ping_avg_ms", "tcp_dl_mbps", "tcp_ul_mbps", "dl_mcs", "dl_mac_mbps", "ul_snr_db", "ul_mcs", "ul_mac_mbps"]
print("  ".join(f"{c:>11}" for c in cols))
for r in rows:
    print("  ".join(f"{r[c]:>11}" for c in cols))
EOF
echo "Results: $OUT_ROOT"
