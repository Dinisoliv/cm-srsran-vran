#!/usr/bin/env bash
# T26: two network slices at once. UE1 stays on slice 1 (SST 1, DNN internet, 10.45.0.0/16 on ogstun);
# UE2 uses the slice-2 SIM (SLICE2_IMSI), which the core puts on slice 2 (SST 3, SD 000001, DNN iot,
# 10.46.0.0/16 on ogstun2). Slice 2 gets a smaller AMBR
# and 5QI 7 in the subscriber data (config/5g/subscriber.env), which Open5GS signals but does not enforce
# (docs/5g_qos_cap.md), so tc caps all of ogstun2 to the same rate. Then measure_multi_ue.sh measures both
# UEs alone and together, and the NGAP capture shows what the core gave each UE.
# Usage: ./scripts/slices.sh   (needs configure_open5gs.sh from T26 or later; nothing else running)
#        CAP_MBPS=<n> sets the tc cap on slice 2 (default: SLICE2_AMBR_MBPS); DURATION, REPS as in measure_multi_ue.sh
# Output: results/slices/<timestamp>/  measure_multi_ue.sh's files, plus ngap.pcap and signalling.txt
# Stops the network and removes the cap at the end.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_DIR/config/5g/subscriber.env"
CAP_MBPS="${CAP_MBPS:-$SLICE2_AMBR_MBPS}"
OUT="$REPO_DIR/results/slices/$(date +%Y%m%d-%H%M%S)"

ip -4 addr show ogstun2 2>/dev/null | grep -q 10.46.0.1 ||
  { echo "ogstun2 (10.46.0.1) is missing. Run ./scripts/configure_open5gs.sh first." >&2; exit 1; }

cleanup() {
  sudo tc qdisc del dev ogstun2 root 2>/dev/null || true
  sudo tc qdisc del dev ogstun2 ingress 2>/dev/null || true
  "$REPO_DIR/scripts/stop_5g.sh" >/dev/null || true
}
trap cleanup EXIT

UE2_IMSI="$SLICE2_IMSI" UE2_ARGS="--nas.apn=$SLICE2_APN" "$REPO_DIR/scripts/start_5g_multi_ue.sh"

ue_ip() { sudo ip netns exec "ue$1" ip -4 -o addr show | awk '$2 != "lo" {sub("/.*", "", $4); print $4; exit}'; }
UE1_IP=$(ue_ip 1); UE2_IP=$(ue_ip 2)
echo "UE1 $UE1_IP (slice 1, DNN $APN)   UE2 $UE2_IP (slice 2, DNN $SLICE2_APN)"
case "$UE2_IP" in 10.46.*) ;; *) echo "UE2 did not get an address from slice 2's 10.46.0.0/16" >&2; exit 1 ;; esac

# The whole of ogstun2 is slice 2, so the cap needs no per-UE filter (unlike qos_cap.sh on ogstun):
# a token bucket on the way to the UEs (downlink) and a policer on what they send (uplink).
sudo tc qdisc add dev ogstun2 root tbf rate "${CAP_MBPS}mbit" burst 64k latency 100ms
sudo tc qdisc add dev ogstun2 handle ffff: ingress
sudo tc filter add dev ogstun2 parent ffff: protocol ip u32 match u32 0 0 \
  police rate "${CAP_MBPS}mbit" burst 256k drop flowid :1
echo "Slice 2 (ogstun2) capped at $CAP_MBPS Mbit/s each way; slice 1 (ogstun) not capped."

mkdir -p "$OUT"
OUT="$OUT" SERVER_IP=10.45.0.1 SERVER_IP_2=10.46.0.1 "$REPO_DIR/scripts/measure_multi_ue.sh"
{
  echo "slices: ue1=$UE1_IP slice1=sst$SST dnn=$APN   ue2=$UE2_IP slice2=sst$SLICE2_SST/sd$SLICE2_SD dnn=$SLICE2_APN"
  echo "slice2: 5qi=$SLICE2_5QI ambr_mbps=$SLICE2_AMBR_MBPS (signalled) tc_cap_mbps=$CAP_MBPS (enforced on ogstun2)"
} >> "$OUT/meta.txt"

# The gNB writes the NGAP capture when it stops.
trap - EXIT
cleanup
sudo cp /tmp/gnb_ngap.pcap "$OUT/ngap.pcap"
sudo chown "$(id -u):$(id -g)" "$OUT/ngap.pcap"
# What the core asked the gNB to set up for each UE: slice, 5QI, session AMBR, and (in the NAS part) DNN and IP.
tshark -r "$OUT/ngap.pcap" -o 'uat:user_dlts:"User 5 (DLT=152)","ngap","0","","0",""' -o nas-5gs.null_decipher:TRUE -Y 'ngap.procedureCode == 29' -V 2>/dev/null |
  grep -E 'Frame [0-9]+:|RAN-UE-NGAP-ID: |sST: |sD: |fiveQI: |pDUSessionAggregateMaximumBitRate(DL|UL): |DNN: |PDU address information: ' |
  sed 's/^ *//' > "$OUT/signalling.txt"
cat "$OUT/signalling.txt"
echo "Results: $OUT"
