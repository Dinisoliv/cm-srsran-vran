#!/usr/bin/env bash
# T21: cap a subscriber's bit rate with its AMBR (Aggregate Maximum Bit Rate) in Open5GS.
# Usage: ./scripts/qos_cap.sh <Mbps|off> [IMSI]     (default IMSI: the one in config/5g/subscriber.env)
#        ./scripts/qos_cap.sh show [IMSI]
#        ./scripts/qos_cap.sh tc <Mbps|off> [UE_IP]  (default UE_IP: the address in netns ue1)
# Sets both the UE-AMBR (all of the UE's sessions) and the session AMBR, the same in both directions.
# "off" puts back the default from configure_open5gs.sh (1 Gbit/s). The new value applies from the
# UE's next registration: restart it (./scripts/stop_5g.sh && ./scripts/start_5g.sh).
#
# Open5GS sends the AMBR to the gNB (NGAP) but neither the UPF nor the srsRAN gNB limits the traffic
# (docs/5g_qos_cap.md). "tc" enforces the cap on ogstun instead, for one UE's IP: a token bucket (htb)
# on the way to the UE (downlink) and a policer that drops above the rate from the UE (uplink).
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"

if [ "${1:-}" = tc ]; then
  RATE="${2:?usage: $0 tc <Mbps|off> [UE_IP]}"
  UE_IP="${3:-$(sudo ip netns exec ue1 ip -4 -o addr show 2>/dev/null | awk '$2 != "lo" {sub("/.*", "", $4); print $4; exit}')}"
  sudo tc qdisc del dev ogstun root 2>/dev/null || true
  sudo tc qdisc del dev ogstun ingress 2>/dev/null || true
  if [ "$RATE" = off ]; then echo "No cap on ogstun."; exit 0; fi
  case "$RATE" in *[!0-9]*|'') echo "Rate must be a whole number of Mbit/s, or off" >&2; exit 1 ;; esac
  [ -n "$UE_IP" ] || { echo "No UE address found in netns ue1; is the network up? Or give UE_IP." >&2; exit 1; }
  # Downlink (core -> UE leaves through ogstun): the UE's packets go to a class limited to RATE, the rest
  # to a class with no real limit.
  sudo tc qdisc add dev ogstun root handle 1: htb default 99
  sudo tc class add dev ogstun parent 1: classid 1:1 htb rate "${RATE}mbit"
  sudo tc class add dev ogstun parent 1: classid 1:99 htb rate 10gbit
  sudo tc filter add dev ogstun parent 1: protocol ip u32 match ip dst "$UE_IP"/32 flowid 1:1
  # Uplink (UE -> core arrives on ogstun): packets above RATE are dropped, and TCP slows down to fit.
  sudo tc qdisc add dev ogstun handle ffff: ingress
  sudo tc filter add dev ogstun parent ffff: protocol ip u32 match ip src "$UE_IP"/32 \
    police rate "${RATE}mbit" burst 256k drop flowid :1
  echo "ogstun: UE $UE_IP capped at $RATE Mbit/s each way."
  exit 0
fi

. "$REPO_DIR/config/5g/subscriber.env"
RATE="${1:?usage: $0 <Mbps|off|show> [IMSI]}"
IMSI="${2:-$IMSI}"

# Open5GS in Docker (install_open5gs_docker.sh) has its own MongoDB container.
if command -v mongosh >/dev/null; then MONGO=(mongosh --quiet mongodb://localhost/open5gs)
else MONGO=(docker exec open5gs-mongodb mongosh --quiet mongodb://localhost/open5gs); fi

show='const s = db.subscribers.findOne({ imsi: "'$IMSI'" });
  if (!s) { print("No subscriber " + "'$IMSI'"); quit(1); }
  const r = a => a.downlink.value * 1000 ** a.downlink.unit / 1e6 + " / " + a.uplink.value * 1000 ** a.uplink.unit / 1e6;
  print("IMSI '$IMSI'  UE-AMBR " + r(s.ambr) + " Mbit/s (DL / UL)  session AMBR " + r(s.slice[0].session[0].ambr) + " Mbit/s");'

if [ "$RATE" != show ]; then
  case "$RATE" in
    off) BPS=1000000000 ;;
    *[!0-9]*|'') echo "Rate must be a whole number of Mbit/s, or off" >&2; exit 1 ;;
    *) BPS=$((RATE * 1000000)) ;;
  esac
  # unit 0 = bit/s; NumberInt holds up to ~2.1 Gbit/s
  ambr="{ downlink: { value: NumberInt($BPS), unit: NumberInt(0) }, uplink: { value: NumberInt($BPS), unit: NumberInt(0) } }"
  "${MONGO[@]}" --eval "
    const r = db.subscribers.updateOne({ imsi: '$IMSI' },
      { \$set: { ambr: $ambr, 'slice.0.session.0.ambr': $ambr } });
    if (r.matchedCount !== 1) { print('No subscriber $IMSI'); quit(1); }"
fi
"${MONGO[@]}" --eval "$show"
