# T32: the presenter's commands for the live demo. demo.sh noise loads this file in the "presenter" pane
# (bash --rcfile). Each command prints a heading and writes when it started and ended to
# $RUN_DIR/demo_times.log, so a rehearsal measures itself: run `timing` at the end.
#   ping           5 pings from the UE to the core
#   web            the real Internet from the UE: ping google.com, then a web page (needs demo.sh ... --internet)
#   speed          8 s TCP download (iperf3), per second
#   noise          ~46 s TCP upload, printed each second, while the uplink noise steps by itself:
#                  clean, SNR 16, 11 and 6 dB, then off. The gNB's uplink MCS follows.
#   noise <SNR>    set the uplink noise by hand: SNR 16, 11, 6, 3 or 0 dB (T17's levels), or off
#   fail           the network restarts with a SIM whose key (K) is wrong: the core rejects it
#   back           the network restarts with the right key, Internet on again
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
  mark begin web; heading "The real Internet, through the 5G network: ping google.com"
  in_ue ping -c 3 google.com | grep -E 'bytes from|rtt' || echo "No answer: is the Internet on? ($REPO_DIR/scripts/internet.sh on)"
  heading "A web page, fetched by the UE"
  # Into a variable, not a file: root cannot write to a user's file in /tmp (fs.protected_regular).
  local out
  if out=$(in_ue curl -sS -m 10 -w '\n%{http_code} %{remote_ip} %{time_total}' https://example.com); then
    echo "$out" | grep -o '<title>[^<]*</title>' | sed 's/<[^>]*>//g; s/^/Page title: /'
    echo "$out" | tail -1 | awk '{ printf "HTTP %s from %s in %.2f s\n", $1, $2, $3 }'
  else
    echo "No answer: is the Internet on? ($REPO_DIR/scripts/internet.sh on)"
  fi
  mark end web
}

speed() {
  mark begin speed; heading "Download: TCP through the cell for 8 s"
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 8 -R -f m | grep -E 'sec' | grep -v sender |
    awk '{ printf "%5s s  %6s Mbit/s%s\n", substr($3, index($3, "-") + 1), $7, (/receiver/ ? "  (average)" : "") }'
  mark end speed
}

set_noise() {   # SNR: T17's uplink noise level (dB full scale) for that SNR under load
  local db
  case "$1" in
    16) db=-25 ;; 11) db=-20 ;; 6) db=-15 ;; 3) db=-12 ;; 0) db=-9 ;; off) db=-999 ;;
    *) echo "usage: noise [16|11|6|3|0|off]"; return 1 ;;
  esac
  "$REPO_DIR/scripts/noise.sh" ul "$db" > /dev/null
}

noise() {
  if [ $# -gt 0 ]; then   # by hand
    set_noise "$1" || return 1
    mark noise "$1"
    if [ "$1" = off ]; then heading "Uplink noise off"; else heading "Uplink noise: SNR about $1 dB"; fi
    return 0
  fi
  mark begin noise; heading "Upload over TCP while noise is added to the uplink (gNB: uplink MCS, right half)"
  set_noise off
  # One line per second: time, rate, and the SNR in force. The noise steps run alongside.
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 46 -f m --forceflush |
    awk -v f="$RUN_DIR/demo_snr" '/sec/ && !/sender|receiver/ {
      snr = "clean"; if ((getline s < f) > 0) snr = s; close(f)
      printf "%5s s  %6s Mbit/s   SNR %s\n", substr($3, index($3, "-") + 1), $7, snr; fflush() }' &
  local iperf=$!
  echo clean > "$RUN_DIR/demo_snr"
  local snr
  sleep 8
  for snr in 16 11 6; do
    set_noise "$snr"; mark noise "$snr"; echo "$snr dB" > "$RUN_DIR/demo_snr"; sleep 10
  done
  set_noise off; mark noise off; echo "clean" > "$RUN_DIR/demo_snr"
  wait "$iperf"
  mark end noise
}

fail() {
  local before; before=$(amf_log | grep -c 'Authentication reject')
  mark begin fail; heading "A SIM with the wrong key (K): does the network let it in?"
  # The whole network restarts with the bad key: restarting only srsUE leaves the noise channel waiting on the old UE.
  "$REPO_DIR/scripts/stop_5g.sh" > /dev/null 2>&1
  UE_ARGS="--usim.k=$BAD_K" ATTACH_TIMEOUT=60 "$REPO_DIR/scripts/start_5g_noise.sh" > /dev/null 2>&1 < /dev/null &
  disown
  for _ in $(seq 40); do
    if [ "$(amf_log | grep -c 'Authentication reject')" -gt "$before" ]; then
      amf_log | grep -E 'Authentication (failure|reject)' | tail -2 | sed -E 's/^[0-9/]+ //; s/ \(\.\.\/src.*//'
      echo "Rejected: the UE could not prove it holds the subscriber's key (5G-AKA, cause #20)."
      mark end fail; return 0
    fi
    sleep 1
  done
  echo "No reject after 40 s: see $RUN_DIR/ue.out and the core pane."
  mark end fail; return 1
}

back() {
  mark begin back; heading "The network again, with the right key"
  pkill -f '[s]tart_5g_noise[.]sh' 2> /dev/null   # fail's start script, still waiting for a session
  "$REPO_DIR/scripts/stop_5g.sh" > /dev/null 2>&1
  "$REPO_DIR/scripts/start_5g_noise.sh" | tail -1
  "$REPO_DIR/scripts/internet.sh" on > /dev/null 2>&1
  mark end back
}

timing() {   # each step's duration, and the total from the first to the last mark
  awk '
    NR == 1 { t0 = $1 }
    $2 == "begin" { b[$3] = $1 }
    $2 == "end" { printf "%-8s %6.1f s\n", $3, $1 - b[$3] }
    $2 == "noise" { printf "  noise %-5s at %6.1f s\n", $3, $1 - t0 }
    { last = $1 }
    END { if (NR) printf "total    %6.1f s (first to last mark)\n", last - t0 }' "$TIMES"
}

sudo -v   # the password now, before the audience is watching
clear
printf '\e[1;36mPresenter commands:\e[0m ping  web  speed  noise  fail   (noise <SNR>  back  timing)\n'
