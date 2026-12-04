#!/usr/bin/env bash
# Stop the 5G setup started by start_5g.sh (UE, then gNB). SIGINT lets them flush logs and captures.
# Open5GS keeps running as system services.
set -uo pipefail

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
