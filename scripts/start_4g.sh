#!/usr/bin/env bash
# T6: start srsEPC, srsENB and srsUE over ZMQ with config/4g and wait for the UE to attach.
# Usage: ./scripts/start_4g.sh   (stop with ./scripts/stop_4g.sh)
# Output: logs in $RUN_DIR (default /tmp/srsran-4g); captures and layer logs at the /tmp paths in config/4g.
#
# The first run on a machine is slow: srsRAN times FFT algorithms (FFTW_MEASURE) and only saves
# the result (/root/.srsran_fftwisdom) on a clean stop. Set ATTACH_TIMEOUT high for that run.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/4g"
RUN_DIR="${RUN_DIR:-/tmp/srsran-4g}"
ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-120}"

if pgrep -x 'srsepc|srsenb|srsue|gnb' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_4g.sh" >&2
  exit 1
fi

# Ask for the password now: the programs below start with sudo in the background, where a prompt hangs.
sudo -v

mkdir -p "$RUN_DIR"
rm -f "$RUN_DIR"/*.out
# srsEPC writes sequence numbers back to its database, so it gets a copy, not the repo file.
cp "$CONF/user_db.csv" "$RUN_DIR/user_db.csv"

# The UE lives in its own network namespace so its traffic must cross the radio link.
ip netns list | grep -qw ue1 || sudo ip netns add ue1

cd "$CONF"   # enb.conf refers to sib.conf, rr.conf and rb.conf by relative path
start() {    # name, args...: run in background, line-buffered, detached from this shell
  local name=$1; shift
  sudo setsid nohup stdbuf -oL -eL "$@" > "$RUN_DIR/$name.out" 2>&1 < "${STDIN_FILE:-/dev/null}" &
}
# srsENB prints its per-UE metrics table (CQI, MCS, bitrate; 1 row per second) only after "t" on its
# console. Feed it "t" so enb.out has the table, like the gNB's console (shown by demo.sh).
printf 't\n' > "$RUN_DIR/enb.stdin"
# VIA_GNURADIO=1: eNB and UE receive from GNU Radio (gnuradio/zmq_broker.grc, start it first)
# instead of from each other. GNU Radio reads their tx ports 2000/2001 and serves 2101/2100.
ENB_RF=() UE_RF=()
if [ "${VIA_GNURADIO:-0}" = 1 ]; then
  ENB_RF=(--rf.device_args="fail_on_disconnect=true,tx_port=tcp://*:2000,rx_port=tcp://localhost:2101,id=enb,base_srate=23.04e6")
  UE_RF=(--rf.device_args="tx_port=tcp://*:2001,rx_port=tcp://localhost:2100,id=ue,base_srate=23.04e6")
fi

# ENB_ARGS / UE_ARGS: extra command-line options, e.g. ENB_ARGS="--rf.tx_gain=50" (gain_sweep_4g.sh).
read -ra ENB_EXTRA <<< "${ENB_ARGS:-}"
read -ra UE_EXTRA <<< "${UE_ARGS:-}"

start epc srsepc epc.conf --hss.db_file="$RUN_DIR/user_db.csv"
sleep 2
STDIN_FILE="$RUN_DIR/enb.stdin" start enb srsenb enb.conf "${ENB_RF[@]}" "${ENB_EXTRA[@]}"
sleep 4
start ue srsue ue.conf "${UE_RF[@]}" "${UE_EXTRA[@]}"

echo "Waiting up to ${ATTACH_TIMEOUT}s for the UE to attach (logs: $RUN_DIR)..."
for _ in $(seq "$ATTACH_TIMEOUT"); do
  if line=$(grep -m1 "Network attach successful" "$RUN_DIR/ue.out"); then
    echo "$line"
    exit 0
  fi
  sleep 1
done
echo "No attach after ${ATTACH_TIMEOUT}s. Last UE output:" >&2
tail -5 "$RUN_DIR/ue.out" >&2
exit 1
