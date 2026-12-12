#!/usr/bin/env bash
# T16: TCP throughput per UE with N UEs in one 5G cell, each UE alone and all at the same time.
# Usage: [NUM_UES=3] ./scripts/start_5g_multi_ue.sh && ./scripts/measure_multi_ue.sh
# The UEs are the ones start_5g_multi_ue.sh started ($RUN_DIR/ues.txt; 2 if that file is missing).
# Output: results/5g_multi_ue/<timestamp>/  ping_ue<n>.txt, iperf_<alone|all>_ue<n>_<dl|ul>_<rep>.json
#         (results from before N UEs call the "all" test "both"),
#         gnb_metrics.txt (the gNB's per-UE table), meta.txt, summary.csv
#
# DL = core -> UE (iperf3 -R), UL = UE -> core. Each UE talks to its own iperf3 server port on the UPF side.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

SERVER_IP="${SERVER_IP:-10.45.0.1}"    # ogstun, the UPF's side of the UEs' sessions
SERVER_IP_2="${SERVER_IP_2:-$SERVER_IP}"   # UE2 on slice 2 (T26) reaches the core on ogstun2, 10.46.0.1
DURATION="${DURATION:-20}"             # seconds per iperf3 run
REPS="${REPS:-2}"                      # runs per test
PING_COUNT="${PING_COUNT:-50}"         # at 0.2 s interval, per UE
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/5g_multi_ue/$(date +%Y%m%d-%H%M%S)}"
in_ue() { local n=$1; shift; sudo ip netns exec "ue$n" "$@"; }
if [ -r "$RUN_DIR/ues.txt" ]; then N=$(grep -c . "$RUN_DIR/ues.txt"); else N=2; fi
UES=$(seq "$N")
srv() { if [ "$1" = 2 ]; then echo "$SERVER_IP_2"; else echo "$SERVER_IP"; fi; }   # the core address UE n pings

for n in $UES; do
  in_ue "$n" ping -c 1 -W 3 "$(srv "$n")" >/dev/null ||
    { echo "UE$n (netns ue$n) cannot reach $(srv "$n"). Is the network up (start_5g_multi_ue.sh)?" >&2; exit 1; }
done
mkdir -p "$OUT"

{
  echo "date=$(date -Iseconds)"
  echo "label=5g_multi_ue ues=$N server_ip=$SERVER_IP server_ip_2=$SERVER_IP_2 duration=$DURATION reps=$REPS ping_count=$PING_COUNT"
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_vendor=$(lscpu | sed -n 's/^Vendor ID: *//p' | head -1) cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "cell=10 MHz (52 PRB), config/5g/gnb_multi_ue.yaml, GNU Radio broker gnuradio/multi_ue_broker.py"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

for n in $UES; do
  echo "Ping UE$n: $PING_COUNT packets..."
  in_ue "$n" ping -c "$PING_COUNT" -i 0.2 "$(srv "$n")" > "$OUT/ping_ue$n.txt"
done

# One iperf3 server per UE: a server handles one test at a time.
for n in $UES; do iperf3 -s -B "$(srv "$n")" -p "520$n" -D --pidfile "$OUT/.iperf3_$n.pid"; done
trap 'for n in $UES; do kill "$(cat "$OUT/.iperf3_$n.pid" 2>/dev/null)" 2>/dev/null || true; rm -f "$OUT/.iperf3_$n.pid"; done' EXIT
sleep 1

run() {    # ue dir file: one iperf3 client in the UE's namespace
  local n=$1 dir=$2 file=$3 flag=()
  [ "$dir" = dl ] && flag=(-R)
  # iperf3 exits non-zero on failure but still writes the error into the JSON; keep going.
  in_ue "$n" iperf3 -c "$(srv "$n")" -p "520$n" -t "$DURATION" -J "${flag[@]}" > "$file" || true
}

for rep in $(seq "$REPS"); do
  for dir in dl ul; do
    for n in $UES; do
      echo "Run $rep/$REPS, $dir: UE$n alone (${DURATION}s)..."
      run "$n" "$dir" "$OUT/iperf_alone_ue${n}_${dir}_${rep}.json"
      sleep 2
    done
    echo "Run $rep/$REPS, $dir: all $N UEs together (${DURATION}s)..."
    pids=()
    for n in $UES; do run "$n" "$dir" "$OUT/iperf_all_ue${n}_${dir}_${rep}.json" & pids+=($!); done
    wait "${pids[@]}"
    sleep 2
  done
done

# The gNB prints one metrics row per UE per second; keep them with the results.
[ -r "$RUN_DIR/gnb.out" ] && cp "$RUN_DIR/gnb.out" "$OUT/gnb_metrics.txt"

python3 - "$OUT" "$N" <<'EOF'
import csv, glob, json, os, re, sys
from collections import defaultdict
out, nues = sys.argv[1], int(sys.argv[2])
rows = []
for n in range(1, nues + 1):
    ping = open(os.path.join(out, f"ping_ue{n}.txt")).read()
    loss = re.search(r"([\d.]+)% packet loss", ping)
    rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", ping)
    rows.append(("ping", f"ue{n}", "", "", "loss_pct", loss.group(1) if loss else ""))
    rows.append(("ping", f"ue{n}", "", "", "rtt_avg_ms", rtt.group(2) if rtt else ""))
mbps = defaultdict(list)
for path in sorted(glob.glob(os.path.join(out, "iperf_*.json"))):
    test, ue, d, rep = re.search(r"iperf_(alone|all|both)_(ue\d)_(dl|ul)_(\d+)\.json", path).groups()
    test = "all" if test == "both" else test   # results from the 2-UE version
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
ues = [f"ue{n}" for n in range(1, nues + 1)]
print(f"\n{'Mbit/s (mean)':<14}" + "".join(f"{u.upper() + ' alone':>11}" for u in ues)
      + "".join(f"{u.upper() + ' all':>9}" for u in ues) + f"{'sum all':>9}")
for d in ("dl", "ul"):
    alone = [avg(("alone", u, d)) for u in ues]
    together = [avg(("all", u, d)) for u in ues]
    print(f"{d.upper():<14}" + "".join(f"{v:>11.1f}" for v in alone) + "".join(f"{v:>9.1f}" for v in together)
          + f"{sum(together):>9.1f}")
for r in rows[:2 * nues]:
    print(f"{r[0]} {r[1]} {r[4]}: {r[5]}")
EOF
echo "Results: $OUT"
