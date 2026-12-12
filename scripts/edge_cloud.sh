#!/usr/bin/env bash
# T25: edge vs. cloud. The same server (web_service.sh) seen through more and more delay, as if it moved from
# the operator's edge to a cloud data centre further away. For each delay, measure_web.sh measures ping,
# page load and video start-up from the UE. The network must be up.
# Usage: ./scripts/edge_cloud.sh <label>     e.g.  ./scripts/start_5g.sh && ./scripts/edge_cloud.sh 5g
#                                                   ./scripts/start_4g.sh && ./scripts/edge_cloud.sh 4g
# Settings: DELAYS (default "0 10 25 50 100", ms added to the round trip), REPS (default 10, per delay)
# Output: results/edge_cloud/<label>/<timestamp>/  delay_<ms>ms/ (measure_web.sh output), summary.csv
#
# tc netem delays every packet that leaves $DEV towards the UE (downlink), so each round trip between the
# UE and the core-side server grows by the delay. The UE's own traffic and the radio are not changed.
# The label picks the network: 5g* -> ogstun and server 10.45.0.1; anything else -> 4G on srsEPC,
# srs_spgw_sgi and 172.16.0.1 (with CORE=open5gs: ogstun and 10.45.0.1). DEV and SERVER_IP override.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
LABEL="${1:?usage: $0 <label>   (e.g. 5g)}"
DELAYS="${DELAYS:-0 10 25 50 100}"
case "$LABEL" in
  5g*) DEV="${DEV:-ogstun}"; SERVER_IP="${SERVER_IP:-10.45.0.1}" ;;
  *) if [ "${CORE:-srsepc}" = open5gs ]; then DEV="${DEV:-ogstun}"; SERVER_IP="${SERVER_IP:-10.45.0.1}"
     else DEV="${DEV:-srs_spgw_sgi}"; SERVER_IP="${SERVER_IP:-172.16.0.1}"; fi ;;
esac
export SERVER_IP
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO_DIR/results/edge_cloud/$LABEL/$(date +%Y%m%d-%H%M%S)"

ip link show "$DEV" >/dev/null || { echo "No interface $DEV; is the network up?" >&2; exit 1; }
# Check before creating the results folder, so a run against a network that is down leaves nothing behind.
sudo ip netns exec "${UE_NETNS:-ue1}" ping -c 1 -W 3 "$SERVER_IP" >/dev/null ||
  { echo "UE in netns ${UE_NETNS:-ue1} cannot reach $SERVER_IP. Is the $LABEL network up?" >&2; exit 1; }
# Put the interface back as it was (start_5g.sh leaves fq_codel as the root queue) on exit, also on Ctrl-C.
trap 'sudo tc qdisc del dev "$DEV" root 2>/dev/null || true' EXIT

mkdir -p "$OUT"
echo "delay_ms,ping_avg_ms,page_ms,video_start_ms,video_all_ms" > "$OUT/summary.csv"

for d in $DELAYS; do
  echo "=== +$d ms"
  if [ "$d" = 0 ]; then
    sudo tc qdisc del dev "$DEV" root 2>/dev/null || true
  else
    # A large queue limit, so packets held back by the delay are never dropped (50 Mbit/s × 100 ms = ~430 packets).
    sudo tc qdisc replace dev "$DEV" root netem delay "${d}ms" limit 10000
  fi
  OUT="$OUT/delay_${d}ms" "$REPO_DIR/scripts/measure_web.sh" "$LABEL" | tail -n 11
  python3 - "$OUT/delay_${d}ms/summary.csv" "$d" >> "$OUT/summary.csv" <<'EOF'
import csv, sys
s = dict(csv.reader(open(sys.argv[1])))
print(",".join([sys.argv[2], s["ping_avg_ms"], s["page_ms_median"], s["video_start_ms_median"], s["video_all_ms_median"]]))
EOF
done

echo
column -s, -t "$OUT/summary.csv"
echo "Results: $OUT"
