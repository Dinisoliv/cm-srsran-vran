#!/usr/bin/env bash
# T17: start 5G with GNU Radio in the ZMQ link, adding white Gaussian noise in each direction
# (gnuradio/noise_channel.grc), against Open5GS. Waits for the PDU session.
# Usage: ./scripts/start_5g_noise.sh   (stop with ./scripts/stop_5g.sh)
#        DL_NOISE_DB=-30 UL_NOISE_DB=-40 ./scripts/start_5g_noise.sh   start with noise (default: none)
#        ./scripts/noise.sh dl -30   change the noise while it runs
#        GNB_ARGS / UE_ARGS: extra command-line options, as in start_5g.sh
#        RLC_QUEUE=256k ./scripts/start_5g_noise.sh   a 256 KB RLC queue for 5QI 9 instead of srsRAN's default
#
#   gNB tx :2000 ──► noise channel (+ DL noise) ──► :2100 UE rx (netns ue1)
#   gNB rx :2001 ◄── noise channel (+ UL noise) ◄── :2101 UE tx
#
# 10 MHz cell (config/5g/gnb_multi_ue.yaml, 11.52 Msps), as in the 2-UE setup: half the samples of 20 MHz
# for GNU Radio to pass. Compare with the T15 5G 10 MHz run without GNU Radio.
# Output: console in $RUN_DIR (default /tmp/srsran-5g): gnb.out, ue.out, noise.out (power and SNR per second).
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
ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-180}"

if pgrep -x 'srsepc|srsenb|srsue|gnb|srsdu|srscu' >/dev/null || pgrep -f '[n]oise_channel[.]py|[m]ulti_ue_broker[.]py' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_4g.sh or ./scripts/stop_5g.sh" >&2
  exit 1
fi
if ! systemctl is-active --quiet open5gs-amfd && command -v docker >/dev/null && ! docker info >/dev/null 2>&1; then
  echo "Cannot reach Docker. If you were just added to the docker group, log out and back in (or run: newgrp docker)." >&2
  exit 1
fi
for nf in nrf amf smf upf ausf udm udr; do
  systemctl is-active --quiet "open5gs-${nf}d" ||
    [ "$(docker inspect -f '{{.State.Running}}' "open5gs-$nf" 2>/dev/null)" = true ] || {
    echo "open5gs-$nf is not running. Run ./scripts/configure_open5gs.sh (or configure_open5gs_docker.sh)" >&2; exit 1; }
done

# Ask for the password now: the programs below start with sudo in the background, where a prompt hangs.
sudo -v

mkdir -p "$RUN_DIR"
rm -f "$RUN_DIR"/*.out
echo "${RLC_QUEUE:-default}" > "$RUN_DIR/rlc_queue"   # measure.sh records it in meta.txt
# Same as start_5g.sh: a bigger ogstun queue avoids TCP retransmits from queue drops (docs/5g_uplink_gain.md).
sudo ip link set ogstun txqueuelen "${OGSTUN_QLEN:-5000}"
ip netns list | grep -qw ue1 || sudo ip netns add ue1
start() {    # name, args...: run in background, line-buffered, detached from this shell
  local name=$1; shift
  sudo setsid nohup stdbuf -oL -eL "$@" > "$RUN_DIR/$name.out" 2>&1 < /dev/null &
}

grcc -o "$RUN_DIR" "$REPO_DIR/gnuradio/noise_channel.grc" > "$RUN_DIR/grcc.out" 2>&1 ||
  { echo "grcc failed:" >&2; cat "$RUN_DIR/grcc.out" >&2; exit 1; }

read -ra GNB_EXTRA <<< "${GNB_ARGS:-}"
read -ra UE_EXTRA <<< "${UE_ARGS:-}"
cd "$CONF"
start gnb gnb -c gnb_multi_ue.yaml "${QOS_CFG[@]}" "${GNB_EXTRA[@]}"
for _ in $(seq 20); do grep -q "gNB started" "$RUN_DIR/gnb.out" 2>/dev/null && break; sleep 1; done
grep -q "Connection to AMF on .* completed" "$RUN_DIR/gnb.out" || {
  echo "gNB did not connect to the AMF. gNB output:" >&2; tail -5 "$RUN_DIR/gnb.out" >&2; exit 1; }

start ue srsue ue.conf \
  --rf.srate=11.52e6 \
  --rf.device_args="tx_port=tcp://127.0.0.1:2101,rx_port=tcp://127.0.0.1:2100,base_srate=11.52e6" \
  --rat.nr.max_nof_prb=52 --rat.nr.nof_prb=52 "${UE_EXTRA[@]}"

# The channel connects last, like the broker in start_5g_multi_ue.sh (srsRAN's multi-UE tutorial order).
start noise python3 -u "$RUN_DIR/noise_channel.py"
for _ in $(seq 20); do
  "$REPO_DIR/scripts/noise.sh" dl "${DL_NOISE_DB:--999}" >/dev/null 2>&1 &&
    "$REPO_DIR/scripts/noise.sh" ul "${UL_NOISE_DB:--999}" >/dev/null 2>&1 && break
  sleep 1
done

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
