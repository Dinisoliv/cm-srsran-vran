#!/usr/bin/env bash
# T34: a dedicated 5G QoS flow for voice. Adds a PCC rule to the subscriber's PDU session in Open5GS: downlink
# UDP from the core-side port PORT (default 5203, the voice stream of measure.sh's mix test; video uses 5201) goes in its own
# QoS flow with 5QI 1 (conversational voice, GBR). The SMF sets it up after the PDU session; the gNB gives it its
# own DRB, which its scheduler serves before the default DRB (5QI 9) that carries the TCP download.
# Usage: ./scripts/voice_qos.sh <on|off|show> [IMSI]   (default IMSI: the one in config/5g/subscriber.env)
#        PORT=<n> GBR_KBPS=<n> (default 128) MBR_KBPS=<n> (default 256)
# Applies from the UE's next registration: restart it (./scripts/stop_5g.sh, then start again).
# Needs srsUE built with config/patches/srsran4g_nr_extra_drb.patch (build_srsran4g.sh): stock srsUE refuses
# the second DRB. Only the downlink is classified; the UE sends all its uplink on the default DRB.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/5g/subscriber.env"
MODE="${1:?usage: $0 <on|off|show> [IMSI]}"
IMSI="${2:-$IMSI}"
PORT="${PORT:-5203}"
GBR_KBPS="${GBR_KBPS:-128}"
MBR_KBPS="${MBR_KBPS:-256}"

# Open5GS in Docker (install_open5gs_docker.sh) has its own MongoDB container.
if command -v mongosh >/dev/null; then MONGO=(mongosh --quiet mongodb://localhost/open5gs)
else MONGO=(docker exec open5gs-mongodb mongosh --quiet mongodb://localhost/open5gs); fi

case "$MODE" in
  on)
    # Open5GS's subscriber format (as its WebUI writes it). Flow direction 1 = downlink; the description is an
    # IPFilterRule, "assigned" is the UE's address. Bit rates in kbit/s (unit 1).
    rule="{ qos: { index: NumberInt(1),
                   arp: { priority_level: NumberInt(2), pre_emption_capability: NumberInt(1), pre_emption_vulnerability: NumberInt(2) },
                   mbr: { downlink: { value: NumberInt($MBR_KBPS), unit: NumberInt(1) }, uplink: { value: NumberInt($MBR_KBPS), unit: NumberInt(1) } },
                   gbr: { downlink: { value: NumberInt($GBR_KBPS), unit: NumberInt(1) }, uplink: { value: NumberInt($GBR_KBPS), unit: NumberInt(1) } } },
            flow: [ { direction: NumberInt(1), description: 'permit out udp from any $PORT to assigned' } ],
            _id: new ObjectId() }"
    update="{ \$set: { 'slice.0.session.0.pcc_rule': [ $rule ] } }" ;;
  off)  update="{ \$set: { 'slice.0.session.0.pcc_rule': [] } }" ;;
  show) update="" ;;
  *) echo "usage: $0 <on|off|show> [IMSI]" >&2; exit 1 ;;
esac

if [ -n "$update" ]; then
  "${MONGO[@]}" --eval "
    const r = db.subscribers.updateOne({ imsi: '$IMSI' }, $update);
    if (r.matchedCount !== 1) { print('No subscriber $IMSI'); quit(1); }"
fi
"${MONGO[@]}" --eval "
  const s = db.subscribers.findOne({ imsi: '$IMSI' });
  if (!s) { print('No subscriber $IMSI'); quit(1); }
  const rules = s.slice[0].session[0].pcc_rule || [];
  if (rules.length === 0) print('IMSI $IMSI: no PCC rule, all traffic in the default QoS flow (5QI ' + s.slice[0].session[0].qos.index + ')');
  rules.forEach(r => print('IMSI $IMSI: 5QI ' + r.qos.index + ', GBR ' + r.qos.gbr.downlink.value + ' kbit/s, flows: ' +
    r.flow.map(f => (f.direction === 1 ? 'DL ' : 'UL ') + f.description).join('; ')));"
[ "$MODE" = show ] || echo "Applies from the UE's next registration."
