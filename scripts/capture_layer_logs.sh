#!/usr/bin/env bash
# T13: one short 4G or 5G run with the radio-layer logs turned up (PHY, MAC, RLC, PDCP, RRC, and SDAP on 5G),
# so each layer's work can be read in the logs: attach, 5 pings, 3 s TCP downlink, 3 s TCP uplink, stop.
# Usage: ./scripts/capture_layer_logs.sh 4g|5g
# Output: captures/<4g|5g>/layers/ with the base station and UE logs (gzipped) and the console output.
set -euo pipefail

GEN="${1:?usage: $0 4g|5g}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO_DIR/captures/$GEN/layers"
in_ue() { sudo ip netns exec ue1 "$@"; }

# info: one line per event (PHY and MAC per slot, RRC messages); debug on RLC and PDCP adds sequence numbers.
UE_LOG="--log.all_level=info --log.rlc_level=debug --log.pdcp_level=debug --log.phy_lib_level=none --log.all_hex_limit=32"
case "$GEN" in
  4g)
    SERVER_IP=172.16.0.1; RAN_LOG=/tmp/enb.log; UE_FILE=/tmp/ue.log; RUN_DIR=/tmp/srsran-4g
    START() { ENB_ARGS="--log.all_level=info --log.rlc_level=debug --log.pdcp_level=debug --log.all_hex_limit=32" \
              UE_ARGS="$UE_LOG" "$REPO_DIR/scripts/start_4g.sh"; }
    STOP() { "$REPO_DIR/scripts/stop_4g.sh"; } ;;
  5g)
    SERVER_IP=10.45.0.1; RAN_LOG=/tmp/gnb.log; UE_FILE=/tmp/ue5g.log; RUN_DIR=/tmp/srsran-5g
    START() { GNB_ARGS="log --phy_level info --mac_level info --rlc_level debug --pdcp_level debug --sdap_level debug --rrc_level info --hex_max_size 32" \
              UE_ARGS="$UE_LOG" "$REPO_DIR/scripts/start_5g.sh"; }
    STOP() { "$REPO_DIR/scripts/stop_5g.sh"; } ;;
  *) echo "usage: $0 4g|5g" >&2; exit 1 ;;
esac

sudo -v
"$REPO_DIR/scripts/stop_4g.sh" >/dev/null; "$REPO_DIR/scripts/stop_5g.sh" >/dev/null
sudo rm -f "$RAN_LOG" "$UE_FILE"
START
sleep 2
in_ue ping -c 5 -i 0.5 "$SERVER_IP"
iperf3 -s -B "$SERVER_IP" -D --pidfile /tmp/t13_iperf.pid; sleep 1
in_ue iperf3 -c "$SERVER_IP" -R -t 3 | tail -4
in_ue iperf3 -c "$SERVER_IP" -t 3 | tail -4
kill "$(cat /tmp/t13_iperf.pid)" 2>/dev/null || true
STOP

mkdir -p "$OUT"
rm -f "$OUT"/*.log.gz
sudo cat "$RAN_LOG" | gzip -9 > "$OUT/$(basename "$RAN_LOG").gz"
sudo cat "$UE_FILE" | gzip -9 > "$OUT/$(basename "$UE_FILE").gz"
for f in "$RUN_DIR"/*.out; do cp "$f" "$OUT/"; done
ls -la "$OUT"
