#!/usr/bin/env bash
# T9: start the srsRAN Project gNB and srsUE (5G SA) over ZMQ against Open5GS, and wait for the PDU session.
# Usage: ./scripts/start_5g.sh   (stop with ./scripts/stop_5g.sh; Open5GS runs as system services)
#        CORE=free5gc ./scripts/start_5g.sh   T29: against free5GC (start_free5gc.sh) instead; AMF 127.0.0.18
#        SPLIT=1 ./scripts/start_5g.sh   T22: the same cell as srscu (cu.yaml) + srsdu (du.yaml) over F1, not one gnb
#        RLC_QUEUE=256k ./scripts/start_5g.sh   a 256 KB RLC queue for 5QI 9 instead of srsRAN's default
# Output: console in $RUN_DIR (default /tmp/srsran-5g); /tmp/gnb.log, /tmp/ue5g.log, /tmp/gnb_{mac,ngap}.pcap
#         SPLIT=1: /tmp/{cu,du}.log, /tmp/cu_{ngap,f1ap}.pcap, /tmp/du_{mac,f1ap}.pcap
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/5g"
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"
# RLC_QUEUE=256k: a 256 KB RLC queue for the default bearer (config/5g/qos_rlc256k.yaml, docs/rlc_queue.md), added
# as a second -c file. Unset: srsRAN's default (6172672 bytes), as in all results up to 13 Dec.
case "${RLC_QUEUE:-default}" in
  default) QOS_CFG=() ;;
  256k) QOS_CFG=(-c "$CONF/qos_rlc256k.yaml") ;;
  *) echo "RLC_QUEUE must be 256k, or unset for srsRAN's default queue" >&2; exit 1 ;;
esac
ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-120}"

# 4G and 5G use the same ZMQ ports (2000/2001) and the same UE namespace.
if pgrep -x 'srsepc|srsenb|srsue|gnb|srsdu|srscu' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_4g.sh or ./scripts/stop_5g.sh" >&2
  exit 1
fi
CORE="${CORE:-open5gs}"
case "$CORE" in
  open5gs) AMF_ARGS=() ;;
  # free5GC's AMF listens on 127.0.0.18; config/free5gc/ matches the rest of gnb.yaml and ue.conf.
  free5gc) AMF_ARGS=(cu_cp amf --addr 127.0.0.18) ;;
  *) echo "CORE must be open5gs or free5gc" >&2; exit 1 ;;
esac
if [ "$CORE" = free5gc ]; then
  for nf in nrf amf smf upf ausf udm udr; do
    pgrep -x "$nf" >/dev/null || { echo "free5GC $nf is not running. Run ./scripts/start_free5gc.sh" >&2; exit 1; }
  done
# Open5GS runs as system services, or in Docker containers (install_open5gs_docker.sh).
elif ! systemctl is-active --quiet open5gs-amfd && command -v docker >/dev/null && ! docker info >/dev/null 2>&1; then
  echo "Cannot reach Docker. If you were just added to the docker group, log out and back in (or run: newgrp docker)." >&2
  exit 1
else
  for nf in nrf amf smf upf ausf udm udr; do
    systemctl is-active --quiet "open5gs-${nf}d" ||
      [ "$(docker inspect -f '{{.State.Running}}' "open5gs-$nf" 2>/dev/null)" = true ] || {
      echo "open5gs-$nf is not running. Run ./scripts/configure_open5gs.sh (or configure_open5gs_docker.sh)" >&2; exit 1; }
  done
fi

# Ask for the password now: the programs below start with sudo in the background, where a prompt hangs.
sudo -v

mkdir -p "$RUN_DIR"
rm -f "$RUN_DIR"/*.out
echo "${RLC_QUEUE:-default}" > "$RUN_DIR/rlc_queue"   # measure.sh records it in meta.txt
# Open5GS creates ogstun with a 500-packet queue, which overflows during TCP downloads and causes
# ~1000 retransmits per 20 s run (docs/5g_uplink_gain.md). Resets when ogstun is recreated.
# free5GC has no ogstun: its UPF forwards in the kernel (gtp5g, device upfgtp).
[ "$CORE" = open5gs ] && sudo ip link set ogstun txqueuelen "${OGSTUN_QLEN:-5000}"
sudo ip netns list | grep -qw ue1 || sudo ip netns add ue1

cd "$CONF"
start() {    # name, args...: run in background, line-buffered, detached from this shell
  local name=$1; shift
  sudo setsid nohup stdbuf -oL -eL "$@" > "$RUN_DIR/$name.out" 2>&1 < /dev/null &
}
# GNB_ARGS / UE_ARGS: extra command-line options, e.g.
#   GNB_ARGS="cell_cfg --channel_bandwidth_MHz 10" UE_ARGS="--rat.nr.nof_prb=52 --rat.nr.max_nof_prb=52"
read -ra GNB_EXTRA <<< "${GNB_ARGS:-}"
read -ra UE_EXTRA <<< "${UE_ARGS:-}"
if [ "${SPLIT:-0}" = 1 ]; then
  # The CU connects to the AMF and listens for the DU; the DU (radio, cell; GNB_ARGS go here) connects to it over F1.
  start cu srscu -c cu.yaml "${QOS_CFG[@]}" "${AMF_ARGS[@]}"
  for _ in $(seq 20); do grep -q "CU started" "$RUN_DIR/cu.out" 2>/dev/null && break; sleep 1; done
  grep -q "Connection to AMF on .* completed" "$RUN_DIR/cu.out" || {
    echo "CU did not connect to the AMF. CU output:" >&2; tail -5 "$RUN_DIR/cu.out" >&2; exit 1; }
  start du srsdu -c du.yaml "${QOS_CFG[@]}" "${GNB_EXTRA[@]}"
  for _ in $(seq 20); do grep -q "DU started" "$RUN_DIR/du.out" 2>/dev/null && break; sleep 1; done
  grep -q "F1-C: Connection to CU-CP on .* completed" "$RUN_DIR/du.out" || {
    echo "DU did not connect to the CU over F1. DU output:" >&2; tail -5 "$RUN_DIR/du.out" >&2; exit 1; }
else
  start gnb gnb -c gnb.yaml "${QOS_CFG[@]}" "${AMF_ARGS[@]}" "${GNB_EXTRA[@]}"
  for _ in $(seq 20); do grep -q "gNB started" "$RUN_DIR/gnb.out" 2>/dev/null && break; sleep 1; done
  grep -q "Connection to AMF on .* completed" "$RUN_DIR/gnb.out" || {
    echo "gNB did not connect to the AMF. gNB output:" >&2; tail -5 "$RUN_DIR/gnb.out" >&2; exit 1; }
fi
start ue srsue ue.conf "${UE_EXTRA[@]}"

echo "Waiting up to ${ATTACH_TIMEOUT}s for the UE to register (logs: $RUN_DIR)..."
for _ in $(seq "$ATTACH_TIMEOUT"); do
  if line=$(grep -m1 "PDU Session Establishment successful" "$RUN_DIR/ue.out"); then
    echo "$line"
    exit 0
  fi
  sleep 1
done
echo "No PDU session after ${ATTACH_TIMEOUT}s. Last UE output:" >&2
tail -5 "$RUN_DIR/ue.out" >&2
exit 1
