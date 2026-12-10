#!/usr/bin/env bash
# T7/T10: latency and throughput baseline between the UE and the core, with the network already up.
# Usage: ./scripts/measure.sh <label>     e.g.  ./scripts/start_4g.sh && ./scripts/measure.sh 4g
# Output: results/<label>/<timestamp>/  ping.txt, iperf_tcp_{dl,ul}_<rep>.json, meta.txt, summary.csv
#
# DL = core -> UE (iperf3 -R), UL = UE -> core. Run without VIA_GNURADIO: GNU Radio slows the link.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
LABEL="${1:?usage: $0 <label>   (e.g. 4g or 5g)}"

UE_NETNS="${UE_NETNS:-ue1}"
# Core side of the UE's PDN: srsEPC SGi (4G), or ogstun when 4G runs on Open5GS (CORE=open5gs, as start_4g.sh)
if [ "${CORE:-srsepc}" = open5gs ]; then SERVER_IP="${SERVER_IP:-10.45.0.1}"; else SERVER_IP="${SERVER_IP:-172.16.0.1}"; fi
DURATION="${DURATION:-20}"             # seconds per iperf3 run
REPS="${REPS:-3}"                      # iperf3 runs per direction
PING_COUNT="${PING_COUNT:-100}"        # at 0.2 s interval

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/$LABEL/$(date +%Y%m%d-%H%M%S)}"   # OUT: set the folder (gain_sweep_4g.sh)
in_ue() { sudo ip netns exec "$UE_NETNS" "$@"; }

if ! in_ue ping -c 1 -W 3 "$SERVER_IP" >/dev/null; then
  echo "UE in netns $UE_NETNS cannot reach $SERVER_IP. Is the network up (start_4g.sh)?" >&2
  exit 1
fi
mkdir -p "$OUT"

{
  echo "date=$(date -Iseconds)"
  echo "label=$LABEL server_ip=$SERVER_IP duration=$DURATION reps=$REPS ping_count=$PING_COUNT"
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_vendor=$(lscpu | sed -n 's/^Vendor ID: *//p' | head -1) cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  # systemd-detect-virt prints "none" and exits 1 on bare metal, so no "|| echo" fallback
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  # The ZMQ radio is CPU-bound: a power-saving profile can halve the throughput.
  profile=$(powerprofilesctl get 2>/dev/null || tuned-adm active 2>/dev/null | sed 's/.*: //' || true)
  echo "power_profile=${profile:-unknown}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

echo "Ping: $PING_COUNT packets..."
in_ue ping -c "$PING_COUNT" -i 0.2 "$SERVER_IP" > "$OUT/ping.txt"

iperf3 -s -B "$SERVER_IP" -D --pidfile "$OUT/.iperf3.pid"
trap 'kill "$(cat "$OUT/.iperf3.pid")" 2>/dev/null; rm -f "$OUT/.iperf3.pid"' EXIT
sleep 1

for rep in $(seq "$REPS"); do
  for dir in dl ul; do
    echo "iperf3 TCP $dir, run $rep/$REPS (${DURATION}s)..."
    flag=(); [ "$dir" = dl ] && flag=(-R)
    # iperf3 exits non-zero on failure but still writes the error into the JSON; keep going.
    in_ue iperf3 -c "$SERVER_IP" -t "$DURATION" -J "${flag[@]}" > "$OUT/iperf_tcp_${dir}_${rep}.json" || true
    sleep 2
  done
done

python3 - "$OUT" <<'EOF'
import csv, glob, json, os, re, sys
out = sys.argv[1]
rows = []
ping = open(os.path.join(out, "ping.txt")).read()
loss = re.search(r"([\d.]+)% packet loss", ping)
rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", ping)
rows.append(("ping", "", "loss_pct", loss.group(1) if loss else ""))
for name, val in zip(("rtt_min_ms", "rtt_avg_ms", "rtt_max_ms", "rtt_mdev_ms"), rtt.groups() if rtt else [""] * 4):
    rows.append(("ping", "", name, val))
for path in sorted(glob.glob(os.path.join(out, "iperf_tcp_*.json"))):
    test, rep = re.search(r"iperf_(tcp_\w+)_(\d+)\.json", path).groups()
    data = json.load(open(path))
    if "error" in data:
        rows.append((test, rep, "error", data["error"]))
        continue
    end = data["end"]
    rows.append((test, rep, "mbps", f'{end["sum_received"]["bits_per_second"] / 1e6:.2f}'))
    rows.append((test, rep, "retransmits", end["sum_sent"].get("retransmits", "")))
with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(("test", "rep", "metric", "value"))
    w.writerows(rows)
for r in rows:
    print(f"{r[0]:<12} {r[1]:>3}  {r[2]:<12} {r[3]}")
EOF
echo "Results: $OUT"
