#!/usr/bin/env bash
# Stop the 5G RAN started by start_5g.sh (srsUE, then gNB). Open5GS keeps running as a service.
# SIGINT lets srsUE deregister and save FFTW wisdom, and the gNB flush its captures.
set -uo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

for p in srsue gnb; do
  pgrep -x "$p" >/dev/null || continue
  sudo pkill -INT -x "$p"
  for _ in $(seq 20); do
    pgrep -x "$p" >/dev/null || continue 2
    sleep 1
  done
  echo "$p still running after 20s, killing." >&2
  sudo pkill -KILL -x "$p"
done
echo "Stopped."
