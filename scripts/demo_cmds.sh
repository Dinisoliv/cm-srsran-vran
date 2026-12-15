# T32: the presenter's commands for the live demo. demo.sh pitch loads this file in the "presenter" pane
# (bash --rcfile). Each command prints a heading and writes when it started and ended to
# $RUN_DIR/demo_times.log, so a rehearsal measures itself: run `timing` at the end.
#   ping           5 pings from the UE to the core
#   web            the real Internet from the UE: ping google.com, then a web page (needs demo.sh ... --internet)
#   speed          8 s TCP download (iperf3), per second
#   qos            voice QoS as in T34: during a TCP download, two identical voice streams (64 kbit/s), one in its
#                  own QoS flow (5QI 1, port 5203, the PCC rule demo.sh turns on), one in the default flow
#                  (5QI 9, port 5204); their jitter side by side, once a second
#   cap            the operator caps this subscriber at 5 Mbit/s (tc on ogstun, T21): the same download, capped
#   noise          ~46 s TCP upload, printed each second, while the uplink noise steps by itself:
#                  clean, SNR 16, 11 and 6 dB, then off. The gNB's uplink MCS follows.
#   noise <SNR>    set the uplink noise by hand: SNR 16, 11, 6, 3 or 0 dB (T17's levels), or off
#   slices         the network restarts with 2 UEs on 2 slices (T16, T26): UE1 on slice 1 (DNN internet),
#                  UE2 on slice 2 (SST 3, DNN iot), slice 2 capped at 5 Mbit/s; both download at once
#   fail           the network restarts with a SIM whose key (K) is wrong: the core rejects it
#   back           the network restarts with the right key, Internet on again
#   timing         how long each step took
#   quit           stops everything, removes the sudo setting (/etc/sudoers.d/demo-pitch) if on, closes the layout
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
# Commands that run in the background (or next to others) get no terminal: input from /dev/null, output and
# errors to a file or pipe. A sudo attached to the terminal puts it in raw mode while its command runs, and
# then every line printed meanwhile starts where the last one ended (a staircase).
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

download() {   # netns server port seconds [label]: a TCP download, one line per second, then the average
  sudo ip netns exec "$1" iperf3 -c "$2" -p "$3" -t "$4" -R -f m --forceflush < /dev/null 2>&1 | grep --line-buffered -E 'sec' |
    grep --line-buffered -v sender | awk -v l="${5:-}" '{ printf "%s%-9s %-13s%s\n", l,
      substr($3, index($3, "-") + 1) " s", $7 " Mbit/s", (/receiver/ ? " (average)" : ""); fflush() }'
}

speed() {
  mark begin speed; heading "Download: TCP through the cell for 8 s"
  download ue1 "$SERVER_IP" "$IPERF_PORT" 8
  mark end speed
}

qos() {
  mark begin qos; heading "Voice next to a download: one voice call in its own QoS flow (5QI 1), one in the default flow (5QI 9)"
  ( voice_run )
  stty sane 2> /dev/null   # in case a sudo was stopped while it held the terminal in raw mode
  mark end qos
}

jitter() { awk '{ for (i = 2; i <= NF; i++) if ($i == "ms") j = $(i - 1) } END { print (j == "" ? "-" : j) }'; }
last_row() { grep -E 'sec' "$1" 2> /dev/null | grep -v -E 'sender|receiver' | tail -1; }

voice_run() {   # in a subshell (qos): no job numbers for the background streams
  local d="$RUN_DIR/voice" i tcp v1 v9
  rm -rf "$d"; mkdir -p "$d"
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 16 -R -f m --forceflush > "$d/tcp.txt" 2>&1 < /dev/null &
  sleep 2   # the download fills the gNB's queue first
  in_ue iperf3 -c "$SERVER_IP" -p 5203 -u -b 64K -l 160 -t 12 -R --forceflush > "$d/5qi1.txt" 2>&1 < /dev/null &
  in_ue iperf3 -c "$SERVER_IP" -p 5204 -u -b 64K -l 160 -t 12 -R --forceflush > "$d/5qi9.txt" 2>&1 < /dev/null &
  printf '%-6s %-14s %-27s %s\n' "Time" "TCP download" "Voice A, own flow (5QI 1)" "Voice B, default flow (5QI 9)"
  for i in $(seq 12); do
    sleep 1
    tcp=$(last_row "$d/tcp.txt" | awk '{ print $7 }')
    v1=$(last_row "$d/5qi1.txt" | jitter); v9=$(last_row "$d/5qi9.txt" | jitter)
    printf '%-6s %-14s %-27s %s\n' "$i s" "${tcp:--} Mbit/s" "jitter $v1 ms" "jitter $v9 ms"
  done
  wait
  v1=$(grep receiver "$d/5qi1.txt" | jitter); v9=$(grep receiver "$d/5qi9.txt" | jitter)
  printf '\e[1mAverage jitter: voice A (5QI 1) %s ms, voice B (5QI 9) %s ms\e[0m\n' "$v1" "$v9"
  [ "$v1" = - ] && echo "No voice flow? The PCC rule applies at registration: ./scripts/voice_qos.sh show"
}

cap() {
  mark begin cap; heading "A rate cap: the operator limits this subscriber to 5 Mbit/s, then the same download"
  "$REPO_DIR/scripts/qos_cap.sh" tc 5 > /dev/null || { mark end cap; return 1; }
  echo "Cap set on the core's side (tc on ogstun): Open5GS signals the AMBR but does not enforce it."
  download ue1 "$SERVER_IP" "$IPERF_PORT" 8
  "$REPO_DIR/scripts/qos_cap.sh" tc off > /dev/null; echo "Cap removed."
  mark end cap
}

uncap() {   # remove qos's and slices' caps, if any are left
  "$REPO_DIR/scripts/qos_cap.sh" tc off > /dev/null 2>&1
  sudo tc qdisc del dev ogstun2 root 2> /dev/null; sudo tc qdisc del dev ogstun2 ingress 2> /dev/null
  return 0
}

slices() {
  mark begin slices; heading "Two UEs on two network slices: the network restarts with 2 UEs"
  local sst sd dnn2 imsi2 cap
  read -r imsi2 dnn2 sst sd cap < <(. "$REPO_DIR/config/5g/subscriber.env"
    echo "$SLICE2_IMSI $SLICE2_APN $SLICE2_SST $SLICE2_SD $SLICE2_AMBR_MBPS")
  pkill -f '[s]tart_5g_noise[.]sh' 2> /dev/null   # fail's start script, if it is still waiting
  uncap; "$REPO_DIR/scripts/stop_5g.sh" > /dev/null 2>&1
  UE2_IMSI=$imsi2 UE2_ARGS="--nas.apn=$dnn2" "$REPO_DIR/scripts/start_5g_multi_ue.sh" > "$RUN_DIR/demo_slices.txt" 2>&1 ||
    { tail -3 "$RUN_DIR/demo_slices.txt"; mark end slices; return 1; }
  "$REPO_DIR/scripts/internet.sh" on > /dev/null 2>&1
  [ -e /tmp/demo_iperf3_2.pid ] || sudo iperf3 -s -B 10.46.0.1 -p 5202 -D --pidfile /tmp/demo_iperf3_2.pid
  # The whole of ogstun2 is slice 2: cap it each way, as in slices.sh.
  sudo tc qdisc add dev ogstun2 root tbf rate "${cap}mbit" burst 64k latency 100ms
  sudo tc qdisc add dev ogstun2 handle ffff: ingress
  sudo tc filter add dev ogstun2 parent ffff: protocol ip u32 match u32 0 0 police rate "${cap}mbit" burst 256k drop flowid :1
  awk -v sst="$sst" -v sd="$sd" -v dnn="$dnn2" -v cap="$cap" '
    $1 == 1 { printf "UE1  %-12s slice 1: SST 1, DNN internet       no cap\n", $3 }
    $1 == 2 { printf "UE2  %-12s slice 2: SST %s SD %s, DNN %s   capped at %s Mbit/s\n", $3, sst, sd, dnn, cap }' "$RUN_DIR/ues.txt"
  heading "Both UEs download at the same time (gNB pane: one row per UE)"
  # In a subshell: an interactive shell would print job numbers for the background download.
  ( download ue1 10.45.0.1 5201 10 "UE1 slice 1 " & download ue2 10.46.0.1 5202 10 "UE2 slice 2 "; wait )
  stty sane 2> /dev/null   # in case a sudo was stopped while it held the terminal in raw mode
  mark end slices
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
  ( noise_sweep )
  stty sane 2> /dev/null   # in case a sudo was stopped while it held the terminal in raw mode
  mark end noise
}

noise_sweep() {   # in a subshell (noise), so the shell prints no job numbers for the background upload
  # One line per second: time, rate, and the SNR in force. The noise steps run alongside.
  in_ue iperf3 -c "$SERVER_IP" -p "$IPERF_PORT" -t 46 -f m --forceflush < /dev/null 2>&1 |
    awk -v f="$RUN_DIR/demo_snr" '/sec/ && !/sender|receiver/ {
      snr = "clean"; if ((getline s < f) > 0) snr = s; close(f)
      printf "%-9s %-13s SNR %s\n", substr($3, index($3, "-") + 1) " s", $7 " Mbit/s", snr; fflush() }' &
  local iperf=$!
  echo clean > "$RUN_DIR/demo_snr"
  local snr
  sleep 8
  for snr in 16 11 6; do
    set_noise "$snr"; mark noise "$snr"; echo "$snr dB" > "$RUN_DIR/demo_snr"; sleep 10
  done
  set_noise off; mark noise off; echo "clean" > "$RUN_DIR/demo_snr"
  wait "$iperf"
}

fail() {
  local before; before=$(amf_log | grep -c 'Authentication reject')
  mark begin fail; heading "A SIM with the wrong key (K): does the network let it in?"
  # The whole network restarts with the bad key: restarting only srsUE leaves the noise channel waiting on the old UE.
  uncap; "$REPO_DIR/scripts/stop_5g.sh" > /dev/null 2>&1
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
  uncap; "$REPO_DIR/scripts/stop_5g.sh" > /dev/null 2>&1
  "$REPO_DIR/scripts/start_5g_noise.sh" | tail -1
  "$REPO_DIR/scripts/internet.sh" on > /dev/null 2>&1
  mark end back
}

quit() {   # the end of the pitch: the network, the caps, the voice rule, the sudo setting, and this layout
  heading "Closing the demo"
  DEMO_KEEP_TMUX=1 "$REPO_DIR/scripts/demo.sh" stop
  # The one-password-for-all-terminals setting from docs/t32_demo.md, if it is there; then forget the password.
  if sudo test -e /etc/sudoers.d/demo-pitch; then
    sudo rm -f /etc/sudoers.d/demo-pitch && echo "Removed /etc/sudoers.d/demo-pitch: sudo asks per terminal again."
  fi
  sudo -k
  echo "Done. Closing the layout."
  sleep 2
  tmux kill-session -t demo 2> /dev/null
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
printf '\e[1;36mPresenter commands:\e[0m ping  web  speed  qos  noise  slices  fail   (cap  noise <SNR>  back  timing  quit)\n'
