#!/usr/bin/env bash
# T16: 5G SA with N UEs at once (1-6, default 2). gNB (config/5g/gnb_multi_ue.yaml, 10 MHz) and N srsUEs over
# ZMQ, joined by the GNU Radio broker (gnuradio/multi_ue_broker.py), against Open5GS. Waits for every PDU session.
# Usage: [NUM_UES=6] ./scripts/start_5g_multi_ue.sh   (stop with ./scripts/stop_5g.sh)
#        UE2_IMSI=<imsi> UE2_ARGS="<srsUE options>" change UE2 only (slice 2 SIM and DNN, T26: scripts/slices.sh)
#        RLC_QUEUE=256k ./scripts/start_5g_multi_ue.sh   a 256 KB RLC queue for 5QI 9 instead of srsRAN's default
# Needs the SIMs in Open5GS (IMSI and EXTRA_IMSIS in config/5g/subscriber.env): re-run
# ./scripts/configure_open5gs.sh (or _docker.sh) once after pulling.
#
#   gNB tx :2000 ──► broker ──► :2100 UE1 rx (netns ue1)      gNB rx :2001 ◄── broker (UE1 + ... + UEN) ◄── :2101 UE1 tx
#                          ├──► :2200 UE2 rx (netns ue2)                                                ◄── :2201 UE2 tx
#                          └──► :2N00 UEN rx (netns ueN)                                                ◄── :2N01 UEN tx
#
# Output: console in $RUN_DIR (default /tmp/srsran-5g): gnb.out (per-UE metrics), ue<i>.out, broker.out;
#         ues.txt, one line per UE: "<i> <IMSI> <IP> <C-RNTI in hex>" (for measure_multi_ue.sh and
#         saturation_sweep_5g.sh); /tmp/gnb.log, /tmp/ue5g_<i>.log, /tmp/gnb_{mac,ngap}.pcap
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
ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-300}"
UL_GAIN="${UL_GAIN:-0.1}"                  # scale of each UE uplink in the broker (like path loss);
                                           # 0.5 still overloads the gNB with two UEs (rsrp "ovl")
NUM_UES="${NUM_UES:-2}"
case "$NUM_UES" in
  [1-6]) ;;
  *) echo "NUM_UES must be 1 to 6, not '$NUM_UES'" >&2; exit 1 ;;
esac
. "$CONF/subscriber.env"
read -r -a IMSIS <<< "$IMSI ${EXTRA_IMSIS:-}"
if [ "${#IMSIS[@]}" -lt "$NUM_UES" ]; then
  echo "NUM_UES=$NUM_UES needs $NUM_UES SIMs; config/5g/subscriber.env has ${#IMSIS[@]} (IMSI and EXTRA_IMSIS)" >&2
  exit 1
fi
[ -z "${UE2_IMSI:-}" ] || [ "$NUM_UES" -lt 2 ] || IMSIS[1]=$UE2_IMSI

if pgrep -x 'srsepc|srsenb|srsue|gnb|srsdu|srscu' >/dev/null || pgrep -f '[m]ulti_ue_broker[.]py' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_4g.sh or ./scripts/stop_5g.sh" >&2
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
rm -f "$RUN_DIR"/*.out "$RUN_DIR/ues.txt"
echo "${RLC_QUEUE:-default}" > "$RUN_DIR/rlc_queue"   # measure.sh records it in meta.txt
# Same as start_5g.sh: a bigger ogstun queue avoids TCP retransmits from queue drops (docs/5g_uplink_gain.md).
sudo ip link set ogstun txqueuelen "${OGSTUN_QLEN:-5000}"
start() {    # name, args...: run in background, line-buffered, detached from this shell
  local name=$1; shift
  sudo setsid nohup stdbuf -oL -eL "$@" > "$RUN_DIR/$name.out" 2>&1 < /dev/null &
}

cd "$CONF"
start gnb gnb -c gnb_multi_ue.yaml "${QOS_CFG[@]}"
for _ in $(seq 20); do grep -q "gNB started" "$RUN_DIR/gnb.out" 2>/dev/null && break; sleep 1; done
grep -q "Connection to AMF on .* completed" "$RUN_DIR/gnb.out" || {
  echo "gNB did not connect to the AMF. gNB output:" >&2; tail -5 "$RUN_DIR/gnb.out" >&2; exit 1; }

# One srsUE per SIM, each in its own network namespace and with its own ZMQ ports (2<i>00, 2<i>01) and log.
# The UEs share config/5g/ue.conf; the command line changes only what differs (srate and PRB for 10 MHz).
for i in $(seq "$NUM_UES"); do
  sudo ip netns list | grep -qw "ue$i" || sudo ip netns add "ue$i"
  mkdir -p "$RUN_DIR/ue$i"
  (cd "$RUN_DIR/ue$i" && start "ue$i" srsue "$CONF/ue.conf" \
    --rf.srate=11.52e6 \
    --rf.device_args="tx_port=tcp://127.0.0.1:2${i}01,rx_port=tcp://127.0.0.1:2${i}00,base_srate=11.52e6" \
    --rat.nr.max_nof_prb=52 --rat.nr.nof_prb=52 \
    --usim.imsi="${IMSIS[$((i - 1))]}" --usim.imei="35349006987331$i" \
    --gw.netns="ue$i" --log.filename="/tmp/ue5g_$i.log" $([ "$i" = 2 ] && echo "${UE2_ARGS:-}"))
done

# The broker connects last, like in srsRAN's multi-UE tutorial: it needs every UE's uplink to feed the gNB.
start broker python3 -u "$REPO_DIR/gnuradio/multi_ue_broker.py" --ues "$NUM_UES" --ul-gain "$UL_GAIN"
broker() {   # call a setter of the running broker over XML-RPC, e.g. broker set_ul_gain 0.1
  python3 -c "import sys, xmlrpc.client as x; getattr(x.ServerProxy('http://localhost:8099'), sys.argv[1])(float(sys.argv[2]))" "$@"
}
for _ in $(seq 20); do broker set_ul_gain "$UL_GAIN" 2>/dev/null && break; sleep 1; done

# All UEs do random access at the same time, like in srsRAN's multi-UE tutorial. That needs srsUE built with
# config/patches/srsran4g_nr_multi_ue.patch (build_srsran4g.sh applies it): unpatched, every srsUE sends preamble 0
# with the same "random" identity, and one UE takes the other's random access as its own.
wait_pdu() {   # ue timeout: wait for the UE's PDU session; print it, or the UE's last output and fail
  local i=$1
  for _ in $(seq "$2"); do grep -qs "PDU Session Establishment successful" "$RUN_DIR/ue$i.out" && break; sleep 1; done
  if line=$(grep -s -m1 "PDU Session Establishment successful" "$RUN_DIR/ue$i.out"); then
    echo "UE$i (netns ue$i, IMSI ${IMSIS[$((i - 1))]}): $line"
  else
    echo "UE$i: no PDU session after $2 s. Last output:" >&2; tail -5 "$RUN_DIR/ue$i.out" >&2; return 1
  fi
}
echo "Waiting up to ${ATTACH_TIMEOUT}s for $NUM_UES UE(s) to register (logs: $RUN_DIR)..."
for i in $(seq "$NUM_UES"); do wait_pdu "$i" "$ATTACH_TIMEOUT"; done

# Which UE is which in the gNB's metrics (rows by C-RNTI) and on the core (IP): $RUN_DIR/ues.txt.
for i in $(seq "$NUM_UES"); do
  ip=$(grep -m1 -o "PDU Session Establishment successful. IP: [0-9.]*" "$RUN_DIR/ue$i.out" | awk '{print $NF}' || true)
  rnti=$(grep -o "c-rnti=0x[0-9a-f]*" "$RUN_DIR/ue$i.out" | tail -1 | cut -dx -f2 || true)
  echo "$i ${IMSIS[$((i - 1))]} ${ip:-?} ${rnti:-?}"
done > "$RUN_DIR/ues.txt"
echo "UEs (number, IMSI, IP, C-RNTI), also in $RUN_DIR/ues.txt:"
sed 's/^/  /' "$RUN_DIR/ues.txt"
