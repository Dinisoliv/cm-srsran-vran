#!/usr/bin/env bash
# T16: where does the 5G cell saturate? With N UEs attached (start_5g_multi_ue.sh), k = 1..N of them receive
# (or send) fixed-rate UDP at the same time. Per k and UE: the rate the gNB delivered, ping during the load,
# UDP loss and jitter, and CPU use.
# Usage: NUM_UES=6 ./scripts/start_5g_multi_ue.sh && [LABEL=equal] [DIR=dl|ul] ./scripts/saturation_sweep_5g.sh
#   RATE=6       Mbit/s per active UE (the 10 MHz cell carries ~28 in total on a fast PC)
#   DURATION=20  seconds per step       REPS=2   sweeps over k        MAX_K=N   largest k
#   DRAIN_LIMIT=30  seconds to wait for the gNB's queues to empty after a step
#   WARMUP=20    seconds of load on all UEs before the first step, not measured: the first traffic after the
#                UEs start can stall the whole ZMQ radio chain for several seconds
# Priority per UE: ./scripts/qos_priority.sh, before starting the UEs (docs/5g_multi_ue.md).
# Output: results/5g_saturation/<LABEL>/<timestamp>/  meta.txt, summary.csv, gnb_metrics.txt, and per step
#         k<k>_r<rep>_ue<i>.json (iperf3), k<k>_r<rep>_ue<i>_ping.txt, cpu_k<k>_r<rep>_{start,end}.txt
#
# The rate comes from the gNB's per-second metrics, not from iperf3: once the cell is full the gNB queues
# several MB per UE, and iperf3's UDP receiver also counts what drains after the sender has stopped.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_IP="${SERVER_IP:-10.45.0.1}"
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"
LABEL="${LABEL:-run}"
DIR="${DIR:-dl}"
RATE="${RATE:-6}"
DURATION="${DURATION:-20}"
REPS="${REPS:-2}"
DRAIN_LIMIT="${DRAIN_LIMIT:-30}"
WARMUP="${WARMUP:-20}"
GNB_OUT="$RUN_DIR/gnb.out"
METRICS="$REPO_DIR/scripts/lib/gnb_metrics.py"

case "$DIR" in dl|ul) ;; *) echo "DIR must be dl or ul" >&2; exit 1 ;; esac
case "$WARMUP" in ''|*[!0-9]*) echo "WARMUP must be a whole number of seconds (0 for none)" >&2; exit 1 ;; esac
for v in RATE DURATION REPS DRAIN_LIMIT; do
  case "${!v}" in ''|*[!0-9]*|0) echo "$v must be a whole number above 0" >&2; exit 1 ;; esac
done
[ -r "$RUN_DIR/ues.txt" ] && [ -r "$GNB_OUT" ] ||
  { echo "No UEs found ($RUN_DIR/ues.txt). Start them first: NUM_UES=6 ./scripts/start_5g_multi_ue.sh" >&2; exit 1; }

# ues.txt: "<i> <IMSI> <IP> <C-RNTI>" per UE, written by start_5g_multi_ue.sh
mapfile -t UE_LINES < "$RUN_DIR/ues.txt"
N=${#UE_LINES[@]}
MAX_K="${MAX_K:-$N}"
case "$MAX_K" in ''|*[!0-9]*|0) echo "MAX_K must be 1 to $N" >&2; exit 1 ;; esac
[ "$MAX_K" -le "$N" ] || { echo "MAX_K=$MAX_K but only $N UEs are running" >&2; exit 1; }
IMSIS=(); RNTIS=()
for line in "${UE_LINES[@]}"; do
  read -r i imsi _ rnti <<< "$line"
  IMSIS+=("$imsi"); RNTIS+=("$rnti")
  [ "$rnti" != "?" ] || echo "Warning: UE$i has no C-RNTI in ues.txt; its gNB rate will be empty" >&2
done

in_ue() { local n=$1; shift; sudo ip netns exec "ue$n" "$@"; }
sudo -v
for n in $(seq "$MAX_K"); do
  in_ue "$n" ping -c 1 -W 3 "$SERVER_IP" >/dev/null ||
    { echo "UE$n (netns ue$n) cannot reach $SERVER_IP. Is it still registered?" >&2; exit 1; }
done

OUT="$REPO_DIR/results/5g_saturation/$LABEL/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
ARPS=()
for n in $(seq "$N"); do
  ARPS+=("$("$REPO_DIR/scripts/qos_priority.sh" show "${IMSIS[$((n - 1))]}" 2>/dev/null | awk '/ARP priority/ {print $NF}')")
done
{
  echo "date=$(date -Iseconds)"
  echo "label=$LABEL ues=$N max_k=$MAX_K dir=$DIR rate_mbps=$RATE duration=$DURATION reps=$REPS warmup=$WARMUP server_ip=$SERVER_IP"
  for n in $(seq "$N"); do echo "ue$n ${UE_LINES[$((n - 1))]#* } arp=${ARPS[$((n - 1))]:-?}"; done
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_vendor=$(lscpu | sed -n 's/^Vendor ID: *//p' | head -1) cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "cell=10 MHz (52 PRB), config/5g/gnb_multi_ue.yaml, GNU Radio broker gnuradio/multi_ue_broker.py"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

# sudo stays valid for the whole sweep; the servers, clients and pings this script starts stop with it.
( while sleep 60; do sudo -n -v 2>/dev/null; done ) &
KEEP=$!
CLIENTS=()
cleanup() {
  kill "$KEEP" 2>/dev/null || true
  for pid in "${CLIENTS[@]}"; do kill "$pid" 2>/dev/null || true; done
  sudo pkill -f "^iperf3 -c $SERVER_IP -p 520[1-9] " 2>/dev/null || true
  sudo pkill -f "^ping -i 0.2 -c [0-9]+ $SERVER_IP$" 2>/dev/null || true
  for n in $(seq "$N"); do
    [ -r "$OUT/.iperf3_$n.pid" ] && { kill "$(cat "$OUT/.iperf3_$n.pid")" 2>/dev/null || true; }
    rm -f "$OUT/.iperf3_$n.pid"
  done
  return 0
}
trap cleanup EXIT
trap 'echo "Interrupted." >&2; exit 130' INT TERM
for n in $(seq "$MAX_K"); do iperf3 -s -B "$SERVER_IP" -p "520$n" -D --pidfile "$OUT/.iperf3_$n.pid"; done
sleep 1

cpu_snap() {   # file: time, the machine's /proc/stat line, utime+stime (ticks) per srsRAN/broker process
  local p comm st
  {
    echo "time $(date +%s.%N)"
    head -1 /proc/stat
    for p in /proc/[0-9]*; do
      read -r comm < "$p/comm" 2>/dev/null || continue
      case "$comm" in
        srsue|gnb) ;;
        python3) grep -qs multi_ue_broker "$p/cmdline" || continue; comm=broker ;;
        *) continue ;;
      esac
      read -r -a st < "$p/stat" 2>/dev/null || continue
      echo "proc $comm ${p#/proc/} $((st[13] + st[14]))"
    done
  } > "$1"
}

drain() {   # step: wait until the gNB's DL queues of all UEs are (nearly) empty, at most DRAIN_LIMIT s
  local step=$1 start=$SECONDS from
  if [ "$DIR" = ul ]; then sleep 5; return 0; fi
  while :; do
    from=$(( $(wc -l < "$GNB_OUT") - 4 * N ))
    [ "$(python3 "$METRICS" buffer "$GNB_OUT" "$((from > 1 ? from : 1))" 0 "${RNTIS[@]}")" -lt 10000 ] && return 0
    if [ $((SECONDS - start)) -ge "$DRAIN_LIMIT" ]; then
      echo "Warning: the gNB queues did not empty within ${DRAIN_LIMIT}s after $step" >&2
      echo "drain_timeout=$step" >> "$OUT/meta.txt"
      return 0
    fi
    sleep 2
  done
}

flag=(); [ "$DIR" = dl ] && flag=(-R)
echo "Sweep $LABEL: $DIR, $RATE Mbit/s UDP per active UE, k = 1..$MAX_K of $N UEs, ${DURATION}s per step, $REPS rep(s)"
if [ "$WARMUP" -gt 0 ]; then
  echo "Warm-up: $RATE Mbit/s to each of the $MAX_K UE(s) for ${WARMUP}s, not measured..."
  CLIENTS=()
  for n in $(seq "$MAX_K"); do
    { in_ue "$n" iperf3 -c "$SERVER_IP" -p "520$n" -u -b "${RATE}M" -t "$WARMUP" "${flag[@]}" > /dev/null 2>&1 || true; } &
    CLIENTS+=($!)
  done
  wait "${CLIENTS[@]}"
  CLIENTS=()
  drain warmup
fi
for rep in $(seq "$REPS"); do
  for k in $(seq "$MAX_K"); do
    step="k${k}_r${rep}"
    echo "Rep $rep/$REPS: $k UE(s) active, $((k * RATE)) Mbit/s offered (${DURATION}s)..."
    echo "$step $(( $(wc -l < "$GNB_OUT") + 1 ))" >> "$OUT/.windows"
    cpu_snap "$OUT/cpu_${step}_start.txt"
    CLIENTS=()
    for n in $(seq "$k"); do
      # iperf3 exits non-zero on failure but still writes the error into the JSON; keep going.
      { in_ue "$n" iperf3 -c "$SERVER_IP" -p "520$n" -u -b "${RATE}M" -t "$DURATION" -J "${flag[@]}" \
          > "$OUT/${step}_ue$n.json" || true; } &
      CLIENTS+=($!)
      { in_ue "$n" ping -i 0.2 -c "$((DURATION * 5))" "$SERVER_IP" > "$OUT/${step}_ue${n}_ping.txt" || true; } &
      CLIENTS+=($!)
    done
    wait "${CLIENTS[@]}"
    CLIENTS=()
    cpu_snap "$OUT/cpu_${step}_end.txt"
    sed -i "\$s/\$/ $(wc -l < "$GNB_OUT")/" "$OUT/.windows"
    drain "$step"
  done
done
cp "$GNB_OUT" "$OUT/gnb_metrics.txt"
mv "$OUT/.windows" "$OUT/windows.txt"

python3 "$REPO_DIR/scripts/lib/sweep_summary.py" "$OUT"
echo "Results: $OUT"
