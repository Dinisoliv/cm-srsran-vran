#!/usr/bin/env bash
# Stop the 4G setup started by start_4g.sh. SIGINT lets srsRAN flush captures and save FFTW wisdom.
# One process at a time: UE and eNB each overwrite /root/.srsran_fftwisdom on exit with what they
# loaded plus what they planned, so stopping them in sequence keeps the file complete.
set -uo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

for p in srsue srsenb srsepc; do
  pgrep -x "$p" >/dev/null || continue
  sudo pkill -INT -x "$p"
  for _ in $(seq 20); do
    pgrep -x "$p" >/dev/null || continue 2
    sleep 1
  done
  echo "$p still running after 20s, killing." >&2
  sudo pkill -KILL -x "$p"
done
# T33: remove the UEs' Internet access (NAT, forwarding, routes) if internet.sh set it up.
"$(dirname "$0")/internet.sh" off
echo "Stopped."
