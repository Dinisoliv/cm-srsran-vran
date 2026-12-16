#!/usr/bin/env bash
# T35: the always-on 5G network. One network with everything on at once, kept up by a watchdog:
#   UE1 on slice 1 (SST 1, DNN internet, 10.45.0.0/16), its voice (downlink UDP from port 5203) in a 5QI 1 flow;
#   UE2 on slice 2 (SST 3, DNN iot, 10.46.0.0/16), capped at SLICE2_AMBR_MBPS; Internet for both UEs;
#   iperf3 servers on the core side: 10.45.0.1:5201 (UE1), :5203 and :5204 (voice), 10.46.0.1:5202 (UE2).
# Usage: ./scripts/network.sh up        start it in the background (or via systemd if installed); waits until up
#        ./scripts/network.sh down      stop it (and a running soak test) and remove everything it added
#        ./scripts/network.sh status    what runs, each UE's address, slice and ping, restarts, last events
#        ./scripts/network.sh install   a systemd service (srsran-network) that starts it at boot; uninstall removes it
#        ./scripts/network.sh run       the supervisor itself, in the foreground, as root (what up and systemd run)
#        CHECK_S=10 FAILS_BEFORE_RESTART=3 GRACE_S=180 CAP_MBPS=<n> ATTACH_TIMEOUT=120
# The watchdog checks every CHECK_S seconds: Open5GS units, gNB, broker and both srsUEs running, each UE pinging
# its gateway, iperf3 servers alive. A core unit or iperf3 server that is down is restarted at once; a RAN check
# that fails FAILS_BEFORE_RESTART times in a row restarts the whole RAN (gNB, broker, UEs: over ZMQ they cannot
# restart one at a time), then Internet and the slice-2 cap again. The core keeps running.
# Logs: /var/log/srsran-network/events.log (one line per event; HEARTBEAT once a minute), run.log (console),
#       /tmp/srsran-5g (the RAN's own output, as with start_5g_multi_ue.sh). Docs: docs/t35_always_on.md
#       restart-<time>/ (the RAN output and logs from just before each watchdog restart, last 10)
set -uo pipefail   # no -e: a failed check must not end the watchdog

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO_DIR/scripts"
. "$REPO_DIR/config/5g/subscriber.env"
STATE_DIR=/run/srsran-network
LOG_DIR=/var/log/srsran-network
EVENTS="$LOG_DIR/events.log"
PIDFILE="$STATE_DIR/run.pid"
STATE="$STATE_DIR/state"
RUN_DIR=/tmp/srsran-5g
UNIT=srsran-network
UNIT_FILE=/etc/systemd/system/$UNIT.service
CHECK_S="${CHECK_S:-10}"
FAILS_BEFORE_RESTART="${FAILS_BEFORE_RESTART:-3}"
# After each RAN start the ZMQ chain runs a backlog for 1-3 min (pings take 1-1.7 s, sometimes time out; also seen in
# T16, docs/5g_multi_ue.md). For GRACE_S seconds only the processes are checked, not the pings.
GRACE_S="${GRACE_S:-180}"
HEARTBEAT_S=60
CAP_MBPS="${CAP_MBPS:-$SLICE2_AMBR_MBPS}"
GATEWAY=(10.45.0.1 10.46.0.1)                 # UE1's and UE2's gateway (ogstun, ogstun2)
IPERF=(10.45.0.1:5201 10.45.0.1:5203 10.45.0.1:5204 10.46.0.1:5202)
NFS="nrf amf smf upf ausf udm udr"

ran_running() { pgrep -x 'srsepc|srsenb|srsue|gnb|srsdu|srscu' >/dev/null || pgrep -f '[m]ulti_ue_broker[.]py|[n]oise_channel[.]py' >/dev/null; }
supervisor_pid() { local p; p=$(cat "$PIDFILE" 2>/dev/null) && [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "$p"; }
unit_installed() { [ -e "$UNIT_FILE" ]; }
need_root() { [ "$(id -u)" = 0 ] || { echo "network.sh $1 runs as root; use ./scripts/network.sh up" >&2; exit 1; }; }

# ---------- used by the supervisor (root) ----------
event() {   # EVENT detail...: one line in events.log and on the console
  local e=$1; shift
  printf '%s %s %s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$e" "$*" | tee -a "$EVENTS"
}
state_set() {   # key value
  touch "$STATE"
  if grep -q "^$1=" "$STATE"; then sed -i "s|^$1=.*|$1=$2|" "$STATE"; else echo "$1=$2" >> "$STATE"; fi
}
state_get() { sed -n "s/^$1=//p" "$STATE" 2>/dev/null; }

cap_slice2() {   # the same cap as slices.sh: token bucket down, policer up, on all of ogstun2
  tc qdisc del dev ogstun2 root 2>/dev/null; tc qdisc del dev ogstun2 ingress 2>/dev/null
  tc qdisc add dev ogstun2 root tbf rate "${CAP_MBPS}mbit" burst 64k latency 100ms &&
  tc qdisc add dev ogstun2 handle ffff: ingress &&
  tc filter add dev ogstun2 parent ffff: protocol ip u32 match u32 0 0 police rate "${CAP_MBPS}mbit" burst 256k drop flowid :1
}
uncap_slice2() { tc qdisc del dev ogstun2 root 2>/dev/null; tc qdisc del dev ogstun2 ingress 2>/dev/null; return 0; }

ran_up() {   # start gNB, broker, UE1 (slice 1) and UE2 (slice 2); Internet; cap. Returns 1 if anything is missing.
  UE2_IMSI="$SLICE2_IMSI" UE2_ARGS="--nas.apn=$SLICE2_APN" ATTACH_TIMEOUT="${ATTACH_TIMEOUT:-120}" \
    "$SCRIPTS/start_5g_multi_ue.sh" >> "$LOG_DIR/ran_start.log" 2>&1 || return 1
  local ip2; ip2=$(awk '$1 == 2 {print $3}' "$RUN_DIR/ues.txt" 2>/dev/null)
  case "$ip2" in 10.46.*) ;; *) RAN_ERR="UE2 got '$ip2', not an address of slice 2 (10.46.0.0/16)"; return 1 ;; esac
  "$SCRIPTS/internet.sh" on >> "$LOG_DIR/ran_start.log" 2>&1 || { RAN_ERR="internet.sh on failed"; return 1; }
  cap_slice2 || { RAN_ERR="tc cap on ogstun2 failed"; return 1; }
}
ran_down() { uncap_slice2; "$SCRIPTS/stop_5g.sh" >> "$LOG_DIR/ran_start.log" 2>&1; return 0; }
ues_line() { awk '{printf "%sue%s=%s", (NR > 1 ? " " : ""), $1, $3}' "$RUN_DIR/ues.txt" 2>/dev/null; }

iperf_up() {   # ip:port: start one iperf3 server as a daemon, with its pidfile
  local ip=${1%:*} port=${1#*:}
  iperf3 -s -D -B "$ip" -p "$port" --pidfile "$STATE_DIR/iperf_$port.pid" 2>/dev/null
}
iperf_alive() { local p; p=$(cat "$STATE_DIR/iperf_${1#*:}.pid" 2>/dev/null) && kill -0 "$p" 2>/dev/null; }
iperf_down() {
  local f
  for f in "$STATE_DIR"/iperf_*.pid; do [ -e "$f" ] && kill "$(cat "$f")" 2>/dev/null; rm -f "$f"; done
  return 0
}

nf_active() { systemctl is-active --quiet "open5gs-${1}d" || [ "$(docker inspect -f '{{.State.Running}}' "open5gs-$1" 2>/dev/null)" = true ]; }
check_core() {   # restart any Open5GS unit (or container) that is not running
  local nf
  for nf in $NFS; do
    nf_active "$nf" && continue
    event RESTART_CORE "open5gs-$nf"
    if systemctl cat "open5gs-${nf}d" >/dev/null 2>&1; then systemctl restart "open5gs-${nf}d"
    else docker start "open5gs-$nf" >/dev/null; fi
  done
}
check_iperf() {
  local s
  for s in "${IPERF[@]}"; do iperf_alive "$s" || { event RESTART_IPERF "$s"; iperf_up "$s"; }; done
}
check_ran() {   # [procs]: sets REASON (empty if healthy) and RTTS ("ue1=31ms ue2=33ms"); "procs": processes only
  REASON="" RTTS=""
  pgrep -x gnb >/dev/null || { REASON="gnb not running"; return; }
  pgrep -f '[m]ulti_ue_broker[.]py' >/dev/null || { REASON="GNU Radio broker not running"; return; }
  [ "$(pgrep -cx srsue)" -ge 2 ] || { REASON="$(pgrep -cx srsue) of 2 srsue running"; return; }
  [ "${1:-}" = procs ] && { RTTS="(grace after start)"; return; }
  local i out rtt
  for i in 1 2; do
    out=$(ip netns exec "ue$i" ping -c 3 -i 0.3 -W 2 -q "${GATEWAY[$((i - 1))]}" 2>&1)
    rtt=$(sed -n 's|^rtt [^=]*= [0-9.]*/\([0-9.]*\)/.*|\1|p' <<< "$out")
    [ -n "$rtt" ] || { REASON="ue$i: no reply from ${GATEWAY[$((i - 1))]}"; return; }
    RTTS+="${RTTS:+ }ue$i=${rtt%.*}ms"
  done
}

keep_logs() {   # the RAN's output before a restart overwrites it: /var/log/srsran-network/restart-<time>/ (last 10 kept)
  local d; d="$LOG_DIR/restart-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$d"
  cp "$RUN_DIR"/*.out "$RUN_DIR/ues.txt" "$d/" 2>/dev/null
  local f; for f in /tmp/gnb.log /tmp/ue5g_1.log /tmp/ue5g_2.log; do [ -e "$f" ] && tail -n 3000 "$f" > "$d/$(basename "$f")"; done
  chmod -R a+r "$d"
  ls -d "$LOG_DIR"/restart-* | head -n -10 | xargs -r rm -rf
}

teardown() {
  iperf_down
  ran_down
  "$SCRIPTS/voice_qos.sh" off >> "$LOG_DIR/ran_start.log" 2>&1
  state_set ready 0
  rm -f "$PIDFILE"
}

run() {
  need_root run
  mkdir -p "$STATE_DIR" "$LOG_DIR"
  if [ -n "$(supervisor_pid)" ]; then echo "Already running (pid $(supervisor_pid))." >&2; exit 1; fi
  if ran_running; then
    echo "srsRAN is already running (a demo or an experiment?). Stop it first, or run: ./scripts/network.sh down" >&2
    exit 1
  fi
  echo $$ > "$PIDFILE"
  # Leftovers of a supervisor that died without cleaning up (systemd restarts it after killing the RAN).
  iperf_down; uncap_slice2; "$SCRIPTS/internet.sh" off >/dev/null 2>&1
  : > "$STATE"
  state_set since "$(date +%Y-%m-%dT%H:%M:%S)"
  state_set ran_restarts 0
  state_set ready 0
  trap 'event DOWN "stopping"; teardown; exit 0' TERM INT

  event START "voice QoS, RAN with 2 UEs on 2 slices, Internet, slice-2 cap ${CAP_MBPS} Mbit/s, iperf3 servers"
  "$SCRIPTS/voice_qos.sh" on >> "$LOG_DIR/ran_start.log" 2>&1 || event WARN "voice_qos.sh on failed: voice stays in 5QI 9"
  RAN_ERR=""
  if ran_up; then
    event UP "$(ues_line)"
    state_set ran_up_at "$(date +%Y-%m-%dT%H:%M:%S)"
  else
    event RAN_FAIL "first start: ${RAN_ERR:-see $LOG_DIR/ran_start.log}; the watchdog retries"
  fi
  local s; for s in "${IPERF[@]}"; do iperf_up "$s"; done
  state_set ready 1

  local fails=0 last_hb=0 now ran_started; ran_started=$(date +%s)
  while :; do
    check_core
    check_iperf
    if [ $(($(date +%s) - ran_started)) -lt "$GRACE_S" ]; then check_ran procs; else check_ran; fi
    if [ -z "$REASON" ]; then
      fails=0
      now=$(date +%s)
      if [ $((now - last_hb)) -ge "$HEARTBEAT_S" ]; then event HEARTBEAT "$RTTS"; last_hb=$now; fi
    else
      fails=$((fails + 1))
      event CHECK_FAIL "$REASON ($fails/$FAILS_BEFORE_RESTART)"
      if [ "$fails" -ge "$FAILS_BEFORE_RESTART" ]; then
        event RESTART_RAN "$REASON"
        keep_logs
        state_set ran_restarts $(( $(state_get ran_restarts) + 1 ))
        ran_down
        RAN_ERR=""
        ran_started=$(date +%s)
        if ran_up; then event RAN_UP "$(ues_line)"; state_set ran_up_at "$(date +%Y-%m-%dT%H:%M:%S)"
        else event RAN_FAIL "${RAN_ERR:-see $LOG_DIR/ran_start.log}; retrying"; fi
        fails=0
      fi
    fi
    sleep "$CHECK_S" & wait $!   # so SIGTERM is handled at once, not after the sleep
  done
}

# ---------- commands for the user ----------
up() {
  if [ -n "$(supervisor_pid)" ]; then echo "Already running. ./scripts/network.sh status"; exit 0; fi
  if ran_running; then
    echo "srsRAN is already running (a demo or an experiment?). Stop it first, or run: ./scripts/network.sh down" >&2
    exit 1
  fi
  sudo -v || exit 1
  sudo mkdir -p "$STATE_DIR" "$LOG_DIR"
  local mark; mark=$(sudo cat "$EVENTS" 2>/dev/null | wc -l)   # the file is root-only: read it through sudo
  if unit_installed; then
    echo "Starting the $UNIT service..."
    sudo systemctl start "$UNIT"
  else
    echo "Starting the supervisor in the background..."
    # The redirection runs inside sudo: /var/log/srsran-network is root's.
    sudo setsid nohup sh -c 'exec "$0" run >> "$1" 2>&1' "$SELF" "$LOG_DIR/run.log" < /dev/null > /dev/null 2>&1 &
  fi
  echo "Waiting for the network (up to ~3 min; events: $EVENTS)..."
  local line i
  for i in $(seq 200); do
    line=$(sudo tail -n +"$((mark + 1))" "$EVENTS" 2>/dev/null | grep -E ' (UP|RAN_FAIL) ' | tail -1)
    [ -n "$line" ] && break
    if [ "$i" -gt 5 ] && ! sudo test -e "$PIDFILE"; then
      echo "The supervisor stopped. Last lines of $LOG_DIR/run.log:" >&2; sudo tail -5 "$LOG_DIR/run.log" >&2; exit 1
    fi
    sleep 1
  done
  case "$line" in
    *" UP "*) echo "Up: ${line#* UP }"; status ;;
    *) echo "${line:-No answer yet}. The watchdog keeps retrying; see ./scripts/network.sh status" >&2; exit 1 ;;
  esac
}

down() {
  local pid
  # A soak test would go on recording a network that is down on purpose: end it first (its summary is still written).
  if pid=$(sudo cat "$STATE_DIR/soak.pid" 2>/dev/null) && [ -n "$pid" ] && sudo kill -0 "$pid" 2>/dev/null; then
    echo "Stopping the soak test (pid $pid) first."; "$SCRIPTS/soak.sh" stop >/dev/null
  fi
  if unit_installed && systemctl is-active --quiet "$UNIT"; then
    echo "Stopping the $UNIT service..."; sudo systemctl stop "$UNIT"
  elif pid=$(sudo cat "$PIDFILE" 2>/dev/null) && [ -n "$pid" ] && sudo kill -0 "$pid" 2>/dev/null; then
    echo "Stopping the supervisor (pid $pid)..."
    sudo kill -TERM "$pid"
    for _ in $(seq 180); do sudo kill -0 "$pid" 2>/dev/null || break; sleep 1; done
    sudo kill -0 "$pid" 2>/dev/null && { echo "Still running after 180 s, killing it." >&2; sudo kill -KILL "$pid"; }
  fi
  # Whatever is left (the supervisor was killed -9, or never cleaned up): remove it directly.
  if ran_running || compgen -G "$STATE_DIR/iperf_*.pid" >/dev/null || tc qdisc show dev ogstun2 2>/dev/null | grep -q tbf ||
     sudo test -e "$PIDFILE"; then
    sudo "$SELF" teardown
  fi
  echo "Down."
}

status() {
  local pid; pid=$(sudo cat "$PIDFILE" 2>/dev/null)
  if [ -z "$pid" ] || ! sudo kill -0 "$pid" 2>/dev/null; then
    echo "Always-on network: not running."
    ran_running && echo "(srsRAN is running, but not started by network.sh.)"
    return 0
  fi
  local how=manual; unit_installed && systemctl is-active --quiet "$UNIT" && how="systemd ($UNIT)"
  echo "Always-on network: running since $(sudo sed -n 's/^since=//p' "$STATE"), $how, supervisor pid $pid"
  echo "RAN restarts by the watchdog: $(sudo sed -n 's/^ran_restarts=//p' "$STATE") (RAN up since $(sudo sed -n 's/^ran_up_at=//p' "$STATE"))"
  # A RAN restart in progress: the last RESTART_RAN has no RAN_UP or RAN_FAIL after it yet.
  local last; last=$(sudo grep -E ' (RESTART_RAN|RAN_UP|RAN_FAIL|UP) ' "$EVENTS" | tail -1)
  case "$last" in *" RESTART_RAN "*) echo "  The watchdog is restarting the RAN (since ${last%% *}): UEs come back in ~30 s." ;; esac
  local i ip rtt slice
  for i in 1 2; do
    ip=$(awk -v i="$i" '$1 == i {print $3}' "$RUN_DIR/ues.txt" 2>/dev/null)
    rtt=$(sudo ip netns exec "ue$i" ping -c 3 -i 0.3 -W 2 -q "${GATEWAY[$((i - 1))]}" 2>/dev/null |
          sed -n 's|^rtt [^=]*= [0-9.]*/\([0-9.]*\)/.*|\1 ms|p')
    if [ "$i" = 1 ]; then slice="slice 1 (SST $SST, DNN $APN)"; else slice="slice 2 (SST $SLICE2_SST, DNN $SLICE2_APN, ${CAP_MBPS} Mbit/s)"; fi
    printf '  UE%s  %-11s %-38s gateway ping %s\n' "$i" "${ip:-?}" "$slice" "${rtt:-no reply}"
  done
  if sudo ip netns exec ue1 ping -c 1 -W 3 -q google.com >/dev/null 2>&1; then echo "  Internet: google.com answers from UE1"
  else echo "  Internet: no answer from google.com"; fi
  "$SCRIPTS/voice_qos.sh" show 2>/dev/null | sed 's/^/  Voice QoS: /'
  echo "Last events ($EVENTS):"
  sudo grep -v ' HEARTBEAT ' "$EVENTS" | tail -5 | sed 's/^/  /'
  sudo tail -1 "$EVENTS" | grep ' HEARTBEAT ' | sed 's/^/  /'
}

install_unit() {
  sed "s|@REPO_DIR@|$REPO_DIR|g" "$REPO_DIR/config/systemd/$UNIT.service" | sudo tee "$UNIT_FILE" >/dev/null
  sudo systemctl daemon-reload
  sudo systemctl enable "$UNIT"
  echo "Installed $UNIT_FILE and enabled it at boot. Start it now with ./scripts/network.sh up"
}
uninstall_unit() {
  unit_installed || { echo "Not installed."; return 0; }
  sudo systemctl disable --now "$UNIT"
  sudo rm -f "$UNIT_FILE"
  sudo systemctl daemon-reload
  echo "Removed $UNIT_FILE."
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  status) status ;;
  run) run ;;
  teardown) need_root teardown; mkdir -p "$LOG_DIR"; event DOWN "teardown"; teardown ;;
  install) install_unit ;;
  uninstall) uninstall_unit ;;
  *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
