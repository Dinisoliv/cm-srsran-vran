#!/usr/bin/env bash
# T16: give a subscriber a higher or lower scheduling priority: the ARP priority level of its PDU session in Open5GS.
# Usage: ./scripts/qos_priority.sh <1-15|off> [IMSI]   (default IMSI: the one in config/5g/subscriber.env)
#        ./scripts/qos_priority.sh show [IMSI]
# 1 is the highest priority, 15 the lowest; "off" puts back 8, the default from configure_open5gs.sh.
# The new value applies from the UE's next registration: restart it (./scripts/stop_5g.sh, then start again).
#
# Open5GS sends the ARP to the gNB with the PDU session (NGAP). The srsRAN gNB's default scheduler policy is
# QoS-aware with priority on, so when the cell is full it serves the UE with the higher priority first
# (docs/5g_multi_ue.md).
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/5g/subscriber.env"
LEVEL="${1:?usage: $0 <1-15|off|show> [IMSI]}"
IMSI="${2:-$IMSI}"

case "$LEVEL" in
  show) ;;
  off) LEVEL=8 ;;
  [1-9]|1[0-5]) ;;
  *) echo "Priority must be a whole number from 1 (highest) to 15 (lowest), off or show" >&2; exit 1 ;;
esac

# Open5GS in Docker (install_open5gs_docker.sh) has its own MongoDB container.
if command -v mongosh >/dev/null; then MONGO=(mongosh --quiet mongodb://localhost/open5gs)
else MONGO=(docker exec open5gs-mongodb mongosh --quiet mongodb://localhost/open5gs); fi

if [ "$LEVEL" != show ]; then
  "${MONGO[@]}" --eval "
    const r = db.subscribers.updateOne({ imsi: '$IMSI' },
      { \$set: { 'slice.0.session.0.qos.arp.priority_level': NumberInt($LEVEL) } });
    if (r.matchedCount !== 1) { print('No subscriber $IMSI'); quit(1); }"
fi
"${MONGO[@]}" --eval "
  const s = db.subscribers.findOne({ imsi: '$IMSI' });
  if (!s) { print('No subscriber $IMSI'); quit(1); }
  print('IMSI $IMSI  ARP priority ' + s.slice[0].session[0].qos.arp.priority_level);"
[ "$LEVEL" = show ] || echo "Applies from the UE's next registration."
