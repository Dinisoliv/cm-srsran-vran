#!/usr/bin/env bash
# Stop the 5G setup started by start_5g.sh (also SPLIT=1: DU before CU), start_5g_multi_ue.sh or start_5g_noise.sh (UEs, then gNB, then
# the GNU Radio broker or noise channel). SIGINT lets them flush logs and captures.
# Open5GS keeps running as system services.
set -uo pipefail

for p in srsue gnb srsdu srscu; do
  pgrep -x "$p" >/dev/null || continue
  sudo pkill -INT -x "$p"
  for _ in $(seq 20); do
    pgrep -x "$p" >/dev/null || continue 2
    sleep 1
  done
  echo "$p still running after 20s, killing." >&2
  sudo pkill -KILL -x "$p"
done
# Multi-UE (T16) and noise (T17): the GNU Radio flowgraph goes last, so the UEs and gNB still exchange samples while they stop.
# The [m] keeps pkill from matching its own sudo, whose command line holds the pattern.
# Its stop handler can hang waiting for ZMQ peers that are already gone, so kill it if SIGINT is not enough.
if pgrep -f '[m]ulti_ue_broker[.]py|[n]oise_channel[.]py' >/dev/null; then
  sudo pkill -INT -f '[m]ulti_ue_broker[.]py|[n]oise_channel[.]py'
  sleep 3
  sudo pkill -KILL -f '[m]ulti_ue_broker[.]py|[n]oise_channel[.]py' 2>/dev/null
fi
# T33: remove the UEs' Internet access (NAT, forwarding, routes) if internet.sh set it up.
"$(dirname "$0")/internet.sh" off
echo "Stopped."
