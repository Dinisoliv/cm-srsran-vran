#!/usr/bin/env bash
# T16: throughput per UE with 2 UEs in one 5G cell, each UE alone and both at the same time.
# Usage: ./scripts/start_5g_multi_ue.sh && ./scripts/measure_multi_ue.sh
# Output: results/5g_multi_ue/<timestamp>/  ping_ue{1,2}.txt, iperf_<alone|both>_ue<n>_<dl|ul>_<rep>.json,
#         gnb_metrics.txt (the gNB's per-UE table), meta.txt, summary.csv
#
# DL = core -> UE (iperf3 -R), UL = UE -> core. Each UE talks to its own iperf3 server port on the UPF side.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

SERVER_IP="${SERVER_IP:-10.45.0.1}"    # ogstun, the UPF's side of the UEs' sessions
SERVER_IPS=("$SERVER_IP" "${SERVER_IP_2:-$SERVER_IP}")   # UE2 on slice 2 (T26) reaches the core on ogstun2, 10.46.0.1
DURATION="${DURATION:-20}"             # seconds per iperf3 run
REPS="${REPS:-2}"                      # runs per test
PING_COUNT="${PING_COUNT:-50}"         # at 0.2 s interval, per UE
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/5g_multi_ue/$(date +%Y%m%d-%H%M%S)}"
in_ue() { local n=$1; shift; sudo ip netns exec "ue$n" "$@"; }

for n in 1 2; do
  in_ue "$n" ping -c 1 -W 3 "${SERVER_IPS[n - 1]}" >/dev/null ||
    { echo "UE$n (netns ue$n) cannot reach ${SERVER_IPS[n - 1]}. Is the network up (start_5g_multi_ue.sh)?" >&2; exit 1; }
done
mkdir -p "$OUT"

{
  echo "date=$(date -Iseconds)"
  echo "label=5g_multi_ue ues=2 server_ips=${SERVER_IPS[*]} duration=$DURATION reps=$REPS ping_count=$PING_COUNT"
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_vendor=$(lscpu | sed -n 's/^Vendor ID: *//p' | head -1) cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "cell=10 MHz (52 PRB), config/5g/gnb_multi_ue.yaml, GNU Radio broker gnuradio/multi_ue_broker.grc"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

for n in 1 2; do
  echo "Ping UE$n: $PING_COUNT packets..."
  in_ue "$n" ping -c "$PING_COUNT" -i 0.2 "${SERVER_IPS[n - 1]}" > "$OUT/ping_ue$n.txt"
done

# One iperf3 server per UE: a server handles one test at a time.
for n in 1 2; do iperf3 -s -B "${SERVER_IPS[n - 1]}" -p "520$n" -D --pidfile "$OUT/.iperf3_$n.pid"; done
trap 'for n in 1 2; do kill "$(cat "$OUT/.iperf3_$n.pid")" 2>/dev/null; rm -f "$OUT/.iperf3_$n.pid"; done' EXIT
sleep 1

run() {    # ue dir file: one iperf3 client in the UE's namespace
  local n=$1 dir=$2 file=$3 flag=()
  [ "$dir" = dl ] && flag=(-R)
  # iperf3 exits non-zero on failure but still writes the error into the JSON; keep going.
  in_ue "$n" iperf3 -c "${SERVER_IPS[n - 1]}" -p "520$n" -t "$DURATION" -J "${flag[@]}" > "$file" || true
}

for rep in $(seq "$REPS"); do
  for dir in dl ul; do
    for n in 1 2; do
      echo "Run $rep/$REPS, $dir: UE$n alone (${DURATION}s)..."
      run "$n" "$dir" "$OUT/iperf_alone_ue${n}_${dir}_${rep}.json"
      sleep 2
    done
    echo "Run $rep/$REPS, $dir: UE1 and UE2 together (${DURATION}s)..."
    run 1 "$dir" "$OUT/iperf_both_ue1_${dir}_${rep}.json" &
    run 2 "$dir" "$OUT/iperf_both_ue2_${dir}_${rep}.json"
    wait
    sleep 2
  done
done

# The gNB prints one metrics row per UE per second; keep them with the results.
[ -r "$RUN_DIR/gnb.out" ] && cp "$RUN_DIR/gnb.out" "$OUT/gnb_metrics.txt"

python3 - "$OUT" <<'EOF'
import csv, glob, json, os, re, sys
from collections import defaultdict
out = sys.argv[1]
rows = []
for n in (1, 2):
    ping = open(os.path.join(out, f"ping_ue{n}.txt")).read()
    loss = re.search(r"([\d.]+)% packet loss", ping)
    rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", ping)
    rows.append(("ping", f"ue{n}", "", "", "loss_pct", loss.group(1) if loss else ""))
    rows.append(("ping", f"ue{n}", "", "", "rtt_avg_ms", rtt.group(2) if rtt else ""))
mbps = defaultdict(list)
for path in sorted(glob.glob(os.path.join(out, "iperf_*.json"))):
    test, ue, d, rep = re.search(r"iperf_(alone|both)_(ue\d)_(dl|ul)_(\d+)\.json", path).groups()
    text = open(path).read()
    if "{" not in text:   # iperf3 died without writing its JSON
        rows.append((test, ue, d, rep, "error", "no output"))
        continue
    data = json.loads(text[text.index("{"):])   # iperf3 can print a WARNING line before the JSON
    if "error" in data:
        rows.append((test, ue, d, rep, "error", data["error"]))
        continue
    v = data["end"]["sum_received"]["bits_per_second"] / 1e6
    rows.append((test, ue, d, rep, "mbps", f"{v:.2f}"))
    rows.append((test, ue, d, rep, "retransmits", data["end"]["sum_sent"].get("retransmits", "")))
    mbps[(test, ue, d)].append(v)
with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(("test", "ue", "dir", "rep", "metric", "value"))
    w.writerows(rows)
avg = lambda k: sum(mbps[k]) / len(mbps[k]) if mbps[k] else float("nan")
print(f"\n{'Mbit/s (mean)':<14}{'UE1 alone':>11}{'UE2 alone':>11}{'UE1 both':>10}{'UE2 both':>10}{'sum both':>10}")
for d in ("dl", "ul"):
    a1, a2, b1, b2 = avg(("alone", "ue1", d)), avg(("alone", "ue2", d)), avg(("both", "ue1", d)), avg(("both", "ue2", d))
    print(f"{d.upper():<14}{a1:>11.1f}{a2:>11.1f}{b1:>10.1f}{b2:>10.1f}{b1 + b2:>10.1f}")
for r in rows[:4]:
    print(f"{r[0]} {r[1]} {r[4]}: {r[5]}")
EOF
echo "Results: $OUT"
