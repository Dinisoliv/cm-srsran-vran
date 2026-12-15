# T32: the presenter's commands for the live demo. demo.sh noise loads this file in the "presenter" pane
# (bash --rcfile). Each command prints a heading and writes when it started and ended to
# $RUN_DIR/demo_times.log, so a rehearsal measures itself: run `timing` at the end.
#   ping           5 pings from the UE to the core
#   web            a real web page from the UE (needs demo.sh ... --internet)
#   speed          8 s TCP download (iperf3), per second
#   up             40 s TCP upload in the background: watch the gNB's uplink columns
#   noise <SNR>    uplink noise for an SNR of 16, 11, 6, 3 or 0 dB (T17's levels); noise off removes it
#   fail           the UE restarts with a wrong key (K): the core rejects it
#   fail full      the same, restarting the whole network (if the UE alone does not reconnect)
#   back           the UE restarts with the right key (after fail), Internet on again
#   timing         how long each step took
# Not a script to run: it is sourced by an interactive shell.

REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
RUN_DIR="${RUN_DIR:-/tmp/srsran-5g}"
SERVER_IP=10.45.0.1
IPERF_PORT=5201
TIMES="$RUN_DIR/demo_times.log"
BAD_K=ffeeddccbbaa99887766554433221100
[ -f ~/.bashrc ] && . ~/.bashrc
PS1='\[\e[1;36m\]demo\[\e[0m\]$ '

mark() { echo "$(date +%s.%N) $*" >> "$TIMES"; }
heading() { printf '\n\e[1;36m▶ %s\e[0m\n' "$*"; }
in_ue() { sudo ip netns exec ue1 "$@"; }
amf_log() {   # the AMF's log, from systemd's Open5GS or the Docker one
  if [ -f /var/log/open5gs/amf.log ] || systemctl is-active --quiet open5gs-amfd; then
    sudo cat /var/log/open5gs/amf.log
  else
    docker logs open5gs-amf 2>&1
  fi
}

ping() {
  mark begin ping; heading "Ping from the UE to the core"
  in_ue ping -c 5 "$SERVER_IP" | tail -n +2
  mark end ping
}

web() {
  mark begin web; heading "A real web page, fetched by the UE through the 5G network"
  local page; page=$(mktemp)
  if in_ue curl -sS -m 10 -o "$page" -w 'HTTP %{http_code} from %{remote_ip} in %{time_total} s\n' https://example.com; then
    grep -o '<title>[^<]*</title>' "$page" | sed 's/<[^>]*>//g; s/^/Page title: /'
  else
    echo "No answer: is the Internet on? (demo.sh noise --internet, or: $REPO_DIR/scripts/internet.sh on)"
  fi
  rm -f "$page"
  mark end web
}

speed() {
  mark begin speed; heading "Download: TCP through the cell for 8 s"
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 8 -R -f m | grep -E 'sec|receiver' | grep -v -E '^- |Interval'
  mark end speed
}

up() {
  mark begin up; heading "Upload for 40 s in the background: watch the gNB's uplink MCS and rate (right half of the table)"
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 40 -f m > "$RUN_DIR/demo_up.txt" 2>&1 &
  disown
  echo "Now:  noise 16,  noise 11,  noise 6,  noise off"
}

noise() {   # T17's uplink noise levels under load: noise power (dB full scale) for each SNR
  local snr=${1:?usage: noise 16|11|6|3|0|off} db
  case "$snr" in
    16) db=-25 ;; 11) db=-20 ;; 6) db=-15 ;; 3) db=-12 ;; 0) db=-9 ;; off) db=-999 ;;
    *) echo "usage: noise 16|11|6|3|0|off"; return 1 ;;
  esac
  mark noise "$snr"
  if [ "$snr" = off ]; then heading "Uplink noise off"; else heading "Uplink noise: SNR about $snr dB"; fi
  "$REPO_DIR/scripts/noise.sh" ul "$db" > /dev/null && echo "The channel pane shows the measured SNR; the gNB's MCS follows in 1-3 s."
}

ue_args() { ps -o args= -C srsue | grep -m1 '^srsue'; }   # the running UE's command line

restart_ue() {   # extra srsUE options...: stop the UE and start it again with the same options plus these
  local args; args=$(ue_args)
  [ -n "$args" ] || { echo "No srsUE running."; return 1; }
  echo "$args" > "$RUN_DIR/demo_ue_args"
  sudo pkill -INT -x srsue
  for _ in $(seq 10); do pgrep -x srsue > /dev/null || break; sleep 1; done
  pgrep -x srsue > /dev/null && sudo pkill -KILL -x srsue
  # shellcheck disable=SC2086  # the UE's options, one word each
  (cd "$REPO_DIR/config/5g" && sudo setsid nohup stdbuf -oL -eL $args "$@" > "$RUN_DIR/ue.out" 2>&1 < /dev/null &)
}

fail() {
  local before; before=$(amf_log | grep -c 'Authentication reject')
  mark begin fail; heading "A SIM with the wrong key (K): does the network let it in?"
  if [ "${1:-}" = full ]; then
    "$REPO_DIR/scripts/stop_5g.sh" > /dev/null
    UE_ARGS="--usim.k=$BAD_K" ATTACH_TIMEOUT=25 "$REPO_DIR/scripts/start_5g_noise.sh" > /dev/null 2>&1
  else
    restart_ue "--usim.k=$BAD_K" || { mark end fail; return 1; }
  fi
  for _ in $(seq 25); do
    if [ "$(amf_log | grep -c 'Authentication reject')" -gt "$before" ]; then
      amf_log | grep -E 'Authentication (failure|reject)' | tail -3 | sed -E 's/^.*(\[gmm\]|\[amf\]) //; s/ \(\.\.\/src.*//'
      echo "Rejected: the UE could not prove it holds the subscriber's key (5G-AKA, cause #20)."
      mark end fail; return 0
    fi
    sleep 1
  done
  echo "No reject after 25 s. Try:  fail full"
  mark end fail; return 1
}

back() {
  mark begin back; heading "The UE again, with the right key"
  local args; args=$(cat "$RUN_DIR/demo_ue_args" 2>/dev/null)
  if [ -n "$(ue_args)" ] && [ -n "$args" ]; then
    sudo pkill -INT -x srsue; sleep 2
    # shellcheck disable=SC2086
    (cd "$REPO_DIR/config/5g" && sudo setsid nohup stdbuf -oL -eL $args > "$RUN_DIR/ue.out" 2>&1 < /dev/null &)
  else
    "$REPO_DIR/scripts/stop_5g.sh" > /dev/null; "$REPO_DIR/scripts/start_5g_noise.sh"
  fi
  for _ in $(seq 40); do grep -q 'PDU Session Establishment successful' "$RUN_DIR/ue.out" 2>/dev/null && break; sleep 1; done
  grep -m1 'PDU Session Establishment successful' "$RUN_DIR/ue.out" || echo "No PDU session yet; see $RUN_DIR/ue.out"
  "$REPO_DIR/scripts/internet.sh" on > /dev/null 2>&1
  mark end back
}

timing() {   # each step's duration, and the total from the first to the last mark
  awk '
    NR == 1 { t0 = $1 }
    $2 == "begin" { b[$3] = $1 }
    $2 == "end" { printf "%-8s %6.1f s\n", $3, $1 - b[$3] }
    $2 == "noise" { printf "  noise %-4s at %6.1f s\n", $3, $1 - t0 }
    { last = $1 }
    END { if (NR) printf "total    %6.1f s (first to last mark)\n", last - t0 }' "$TIMES"
}

sudo -v   # the password now, before the audience is watching
clear
printf '\e[1;36mPresenter commands:\e[0m ping  web  speed  up  noise 16|11|6|off  fail  (back  timing)\n'
