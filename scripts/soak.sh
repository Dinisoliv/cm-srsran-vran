#!/usr/bin/env bash
# T35: soak test of the always-on network (network.sh up first). Runs in the background for HOURS (default 8):
#   every minute, each UE pings its gateway (10 pings) and google.com (3 pings);
#   every IPERF_EVERY_MIN minutes (default 10), a 10 s TCP download to each UE in turn (UE1 :5201, UE2 :5202, capped).
# Usage: ./scripts/soak.sh [HOURS]          SOAK_MINUTES=<n> instead of HOURS for a short check
#        ./scripts/soak.sh stop             end a running soak test early (the summary is still written)
# Output: results/always_on/<timestamp>/  samples.csv (time,ue,target,rtt_ms,loss_pct,dl_mbps; empty = failed),
#         events.log (the watchdog's events in that window), meta.txt, soak.log, summary.md (scripts/lib/soak_summary.py)
set -uo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SELF="$REPO_DIR/scripts/soak.sh"
EVENTS=/var/log/srsran-network/events.log
PIDFILE=/run/srsran-network/soak.pid
GATEWAY=(10.45.0.1 10.46.0.1)
IPERF_PORT=(5201 5202)
IPERF_EVERY_MIN="${4:-${IPERF_EVERY_MIN:-10}}"   # passed as an argument: sudo drops the environment

now() { date +%Y-%m-%dT%H:%M:%S; }

ping_row() {   # t ue netns target host count: one CSV row from ping's summary
  local out loss rtt
  out=$(ip netns exec "$3" ping -c "$6" -i 0.2 -W 2 -q "$5" 2>&1)
  loss=$(sed -n 's/.* \([0-9.]*\)% packet loss.*/\1/p' <<< "$out")
  rtt=$(sed -n 's|^rtt [^=]*= [0-9.]*/\([0-9.]*\)/.*|\1|p' <<< "$out")
  echo "$1,$2,$4,$rtt,$loss,"
}
iperf_row() {   # t ue: a 10 s download from the core-side server to the UE
  local i=$2 mbps
  mbps=$(ip netns exec "ue$i" timeout 30 iperf3 -c "${GATEWAY[$((i - 1))]}" -p "${IPERF_PORT[$((i - 1))]}" -R -t 10 -J < /dev/null 2>/dev/null |
         python3 -c 'import json, sys; print(round(json.load(sys.stdin)["end"]["sum_received"]["bits_per_second"] / 1e6, 2))' 2>/dev/null)
  echo "$1,$i,iperf,,,$mbps"
}

finish() {
  local out=$1 start=$2
  awk -v s="$start" '$1 >= s' "$EVENTS" > "$out/events.log" 2>/dev/null
  echo "end=$(now)" >> "$out/meta.txt"
  python3 "$REPO_DIR/scripts/lib/soak_summary.py" "$out/samples.csv" "$out/events.log" > "$out/summary.md"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:$SUDO_GID" "$out"
  rm -f "$PIDFILE"
  cat "$out/summary.md"
}

soak() {   # out seconds (as root, in the background)
  local out=$1 secs=$2 start t0 n=0 i t
  start=$(now); t0=$(date +%s)
  echo $$ > "$PIDFILE"
  trap 'finish "$out" "$start"; exit 0' TERM INT
  {
    echo "start=$start"
    echo "seconds=$secs iperf_every_min=$IPERF_EVERY_MIN"
    echo "commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null)"
    sed 's/^/network_/' /run/srsran-network/state 2>/dev/null
  } > "$out/meta.txt"
  echo "time,ue,target,rtt_ms,loss_pct,dl_mbps" > "$out/samples.csv"
  while [ $(($(date +%s) - t0)) -lt "$secs" ]; do
    t=$(now)
    for i in 1 2; do
      ping_row "$t" "$i" "ue$i" gateway "${GATEWAY[$((i - 1))]}" 10
      ping_row "$t" "$i" "ue$i" internet google.com 3
    done >> "$out/samples.csv"
    if [ $((n % IPERF_EVERY_MIN)) = 0 ]; then
      for i in 1 2; do iperf_row "$t" "$i"; done >> "$out/samples.csv"
    fi
    echo "$t sample $n done" >> "$out/soak.log"
    n=$((n + 1))
    # next sample one minute after the previous one started
    sleep $(( t0 + n * 60 - $(date +%s) > 0 ? t0 + n * 60 - $(date +%s) : 0 )) & wait $!
  done
  finish "$out" "$start"
}

case "${1:-}" in
  --run) soak "$2" "$3"; exit 0 ;;   # out seconds iperf_every_min
  stop)
    pid=$(sudo cat "$PIDFILE" 2>/dev/null) || { echo "No soak test running."; exit 0; }
    sudo kill -TERM "$pid" && echo "Stopping the soak test (pid $pid); summary in its results folder."; exit 0 ;;
esac

HOURS="${1:-8}"
SECS=$(python3 -c "print(int(float('${SOAK_MINUTES:-0}') * 60 or float('$HOURS') * 3600))") ||
  { echo "usage: $0 [HOURS] | stop" >&2; exit 1; }
sudo -v || exit 1
if ! pid=$(sudo cat /run/srsran-network/run.pid 2>/dev/null) || ! sudo kill -0 "$pid" 2>/dev/null; then
  echo "The always-on network is not running. Start it first: ./scripts/network.sh up" >&2; exit 1
fi
if pid=$(sudo cat "$PIDFILE" 2>/dev/null) && sudo kill -0 "$pid" 2>/dev/null; then
  echo "A soak test is already running (pid $pid). ./scripts/soak.sh stop ends it." >&2; exit 1
fi
OUT="$REPO_DIR/results/always_on/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
sudo setsid nohup "$SELF" --run "$OUT" "$SECS" "$IPERF_EVERY_MIN" > "$OUT/soak.out" 2>&1 < /dev/null &
echo "Soak test running for $((SECS / 60)) min in the background. Results: $OUT"
echo "Progress: tail -f $OUT/soak.log    End early: ./scripts/soak.sh stop"
