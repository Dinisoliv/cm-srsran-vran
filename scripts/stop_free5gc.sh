#!/usr/bin/env bash
# T29: stop free5GC (started by start_free5gc.sh) and start again the Open5GS functions it stopped.
# Stop the RAN first (./scripts/stop_5g.sh).
set -uo pipefail

RUN_DIR="${FREE5GC_RUN_DIR:-/tmp/free5gc}"

# Reverse start order: control plane, then the UPF, which removes upfgtp on exit.
for p in webconsole nef chf ausf nssf udm pcf udr smf amf nrf upf; do
  pgrep -x "$p" >/dev/null || continue
  sudo pkill -INT -x "$p"
  for _ in $(seq 10); do
    pgrep -x "$p" >/dev/null || continue 2
    sleep 1
  done
  echo "$p still running after 10s, killing." >&2
  sudo pkill -KILL -x "$p"
done
sudo ip link del f5gc-srv 2>/dev/null
# A killed UPF leaves upfgtp behind, and the next UPF cannot create it.
sudo ip link del upfgtp 2>/dev/null

if [ -s "$RUN_DIR/open5gs_stopped" ]; then
  while read -r kind names; do
    # shellcheck disable=SC2086  # names is a list
    case "$kind" in
      systemd) sudo systemctl start $names ;;
      docker) docker start $names >/dev/null ;;
    esac
  done < "$RUN_DIR/open5gs_stopped"
  echo "Started Open5GS again: $(cut -d' ' -f2- "$RUN_DIR/open5gs_stopped" | tr '\n' ' ')"
  rm -f "$RUN_DIR/open5gs_stopped"
fi
echo "Stopped."
