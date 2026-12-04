#!/usr/bin/env bash
# T9: start the srsRAN Project gNB and srsUE over ZMQ with config/5g, against the Open5GS core,
# and wait for the UE to register and get a PDU session.
# Usage: ./scripts/start_5g.sh   (stop with ./scripts/stop_5g.sh; Open5GS keeps running as a service)
# Output: console logs in $RUN_DIR (default /tmp/srsran-5g); /tmp/gnb.log, /tmp/ue5g.log;
#         captures /tmp/gnb_mac.pcap and /tmp/gnb_ngap.pcap.
#
# The first run on a machine is slow: srsUE times FFT algorithms for the NR sizes and saves the
# result (/root/.srsran_fftwisdom) on a clean stop. Set ATTACH_TIMEOUT high for that run.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO_DIR/config/5g"
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"
ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-180}"

if ! systemctl is-active --quiet open5gs-amfd; then
  echo "Open5GS is not running. Run scripts/install_open5gs.sh and scripts/configure_open5gs.sh." >&2
  exit 1
fi
# 4G and 5G use the same ZMQ ports (2000/2001), so only one can run.
if pgrep -x 'gnb|srsue|srsenb|srsepc' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_5g.sh or ./scripts/stop_4g.sh" >&2
  exit 1
fi

mkdir -p "$RUN_DIR"
rm -f "$RUN_DIR"/*.out

# The UE lives in its own network namespace so its traffic must cross the radio link.
ip netns list | grep -qw ue1 || sudo ip netns add ue1

cd "$CONF"
start() {    # name, args...: run in background, line-buffered, detached from this shell
  local name=$1; shift
  sudo setsid nohup stdbuf -oL -eL "$@" > "$RUN_DIR/$name.out" 2>&1 < /dev/null &
}

start gnb gnb -c gnb_zmq.yml
for _ in $(seq 30); do
  grep -q "N2: Connection to AMF.*completed" "$RUN_DIR/gnb.out" && break
  sleep 1
done
if ! grep -q "N2: Connection to AMF.*completed" "$RUN_DIR/gnb.out"; then
  echo "gNB did not connect to the AMF. Last gNB output:" >&2
  tail -5 "$RUN_DIR/gnb.out" >&2
  exit 1
fi

start ue srsue ue_zmq.conf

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
