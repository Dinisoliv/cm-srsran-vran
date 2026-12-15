#!/usr/bin/env bash
# T14: live demo. Starts the network with one command, then shows it in a tmux layout: the cell's console
# (per-UE metrics, one row per second), the UE console, the core's log, and a shell inside each UE
# that is already pinging the core.
# Usage: ./scripts/demo.sh [5g|4g|multi|noise|pitch] [--internet]   (default 5g; multi = 2 UEs, start_5g_multi_ue.sh)
#        pitch: the pitch demo (T32), the same as noise --internet. See docs/t32_demo.md.
#        noise: 5G with the GNU Radio noise channel (start_5g_noise.sh, 10 MHz) and a
#        layout for a projector: gNB metrics rows only, a presenter shell with short commands
#        (scripts/demo_cmds.sh: ping, web, speed, qos (5QI 1 voice), noise, slices, fail, timing, quit), the channel's SNR, and
#        the AMF's registration and reject lines. Every step's time goes to /tmp/srsran-5g/demo_times.log.
#        --internet: the UEs also reach the Internet (internet.sh, T33); the UE shells show a curl to try
#        ./scripts/demo.sh stop            stops the network and closes the layout (DEMO_KEEP_TMUX=1: leaves it open)
# In tmux: Ctrl-b then an arrow key moves between panes, Ctrl-b z zooms one, Ctrl-b d leaves it running.
# Run `tmux attach -t demo` to come back.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
command -v tmux >/dev/null || { echo "tmux is missing: sudo apt install tmux (or re-run scripts/setup.sh)" >&2; exit 1; }

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-5g}"
INTERNET="${2:-}"
[ "$MODE" = --internet ] && { MODE=5g; INTERNET=--internet; }
[ "$MODE" = pitch ] && { MODE=noise; INTERNET=--internet; }
case "$INTERNET" in ""|--internet) ;; *) echo "usage: $0 [5g|4g|multi|noise|pitch|stop] [--internet]" >&2; exit 1 ;; esac
SESSION=demo
IPERF_PID=/tmp/demo_iperf3_   # + UE number + .pid

if [ "$MODE" = stop ]; then
  # iperf3 writes its pidfile as root, readable by root only
  for f in "$IPERF_PID"*.pid; do
    [ -e "$f" ] && { sudo kill "$(sudo cat "$f")" 2>/dev/null || true; }; sudo rm -f "$f"
  done
  # T32: the voice rule demo.sh noise/pitch turned on (other tests expect none), and the caps the presenter
  # commands may have left (cap on ogstun, slices on ogstun2)
  "$REPO_DIR/scripts/voice_qos.sh" off >/dev/null 2>&1 || true
  # tc fails when there is no cap to remove; with set -e that must not end the stop early.
  for dev in ogstun ogstun2; do
    sudo tc qdisc del dev "$dev" root 2>/dev/null || true
    sudo tc qdisc del dev "$dev" ingress 2>/dev/null || true
  done
  if pgrep -x srsenb >/dev/null || pgrep -x srsepc >/dev/null; then "$REPO_DIR/scripts/stop_4g.sh"; fi
  if pgrep -x 'gnb|srsdu|srscu' >/dev/null || pgrep -x srsue >/dev/null ||
     pgrep -f '[n]oise_channel[.]py|[m]ulti_ue_broker[.]py' >/dev/null; then "$REPO_DIR/scripts/stop_5g.sh"; fi
  # The layout last: run from inside it (the presenter's quit), killing it first would stop this script too.
  [ -n "${DEMO_KEEP_TMUX:-}" ] || tmux kill-session -t "$SESSION" 2>/dev/null || true
  exit 0
fi

if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "A demo is already running: tmux attach -t $SESSION (or ./scripts/demo.sh stop)" >&2
  exit 1
fi

case "$MODE" in
  5g)    START=start_5g.sh;          RUN=/tmp/srsran-5g; SERVER_IP=10.45.0.1;  UES=(1) ;;
  multi) START=start_5g_multi_ue.sh; RUN=/tmp/srsran-5g; SERVER_IP=10.45.0.1;  UES=(1 2) ;;
  noise) START=start_5g_noise.sh;    RUN=/tmp/srsran-5g; SERVER_IP=10.45.0.1;  UES=(1) ;;
  4g)    START=start_4g.sh;          RUN=/tmp/srsran-4g; SERVER_IP=172.16.0.1; UES=(1) ;;
  *) echo "usage: $0 [5g|4g|multi|noise|pitch|stop]" >&2; exit 1 ;;
esac

# noise: time every step from here (demo_cmds.sh adds the presenter's steps).
TIMES=$RUN/demo_times.log
if [ "$MODE" = noise ]; then
  mkdir -p "$RUN"; echo "$(date +%s.%N) begin start" > "$TIMES"
  # T34's voice rule (5QI 1 for downlink UDP from port 5203), before the UE registers: the qos command uses it.
  "$REPO_DIR/scripts/voice_qos.sh" on > /dev/null || echo "voice_qos.sh on failed: qos will show no 5QI 1 flow" >&2
fi
"$REPO_DIR/scripts/$START"
[ -n "$INTERNET" ] && "$REPO_DIR/scripts/internet.sh" on
[ "$MODE" = noise ] && echo "$(date +%s.%N) end start" >> "$TIMES"

# One iperf3 server per UE on the core side (port 520n), so the UE shells can run throughput tests at the
# same time: a server handles one test at a time.
for n in "${UES[@]}"; do sudo iperf3 -s -B "$SERVER_IP" -p "520$n" -D --pidfile "$IPERF_PID$n.pid"; done
# noise: the qos command's two voice streams, port 5203 (5QI 1 flow) and 5204 (default flow)
if [ "$MODE" = noise ]; then
  for p in 5203 5204; do sudo iperf3 -s -B "$SERVER_IP" -p "$p" -D --pidfile "${IPERF_PID}v$p.pid"; done
fi

# Core log: the AMF and SMF for 5G (registration and PDU session), srsEPC for 4G.
if [ "$MODE" = 4g ]; then
  CORE="tail -n +1 -f $RUN/epc.out"
elif systemctl is-active --quiet open5gs-amfd; then
  CORE="sudo tail -n 20 -f /var/log/open5gs/amf.log /var/log/open5gs/smf.log"
else
  CORE="docker logs -f --tail 20 open5gs-amf"
fi
CELL=$([ "$MODE" = 4g ] && echo enb || echo gnb)

if [ "$MODE" = noise ]; then
  # Layout for the projector:  gNB metrics rows (top, full width) / presenter shell | channel SNR over core.
  # tail -F: fail full restarts the network, which recreates the .out files.
  GNB_ROWS="tail -n +1 -F $RUN/gnb.out 2>/dev/null | grep --line-buffered -E '^ *pci +rnti|^ +[0-9]+ +[0-9a-f]+ +[|]'"
  SNR="tail -n 2 -F $RUN/noise.out 2>/dev/null | grep --line-buffered -E '^(DL|UL):'"
  KEY='gNB-N2 accepted.* in master|InitialUEMessage|Registration (request|complete)|Authentication|[Rr]eject|PDU Session'
  CORE_KEY="$CORE 2>&1 | grep --line-buffered -E '$KEY' | sed -u -E 's/^[0-9/]+ //; s/ \\(\\.\\.\\/src.*//'"
  tmux new-session -d -s "$SESSION" -x 200 -y 50 -n noise "bash -c \"$GNB_ROWS\""
  tmux set -t "$SESSION" pane-border-status top
  tmux set -t "$SESSION" mouse on
  tmux set -t "$SESSION" remain-on-exit on   # a pane whose command ends stays, so the layout does not shift
  tmux select-pane -t "$SESSION:0.0" -T "gNB metrics: downlink (left) | uplink (right), one row per second"
  tmux split-window -t "$SESSION:0.0" -v -l 55% \
    "REPO_DIR=$REPO_DIR RUN_DIR=$RUN bash --rcfile $REPO_DIR/scripts/demo_cmds.sh -i"
  tmux select-pane -T "presenter"
  tmux split-window -t "$SESSION:0.1" -h -l 45% "bash -c \"$SNR\""
  tmux select-pane -T "channel: power and SNR per direction"
  tmux split-window -t "$SESSION:0.2" -v -l 70% "bash -c \"$CORE_KEY\""
  tmux select-pane -T "core (AMF): registration and rejects"
  tmux select-pane -t "$SESSION:0.1"
  if [ -n "${TMUX:-}" ]; then tmux switch-client -t "$SESSION"; else tmux attach -t "$SESSION"; fi
  exit 0
fi

ue_shell() {   # n: a root shell in the UE's namespace that starts with a ping; Ctrl-C stops the ping only
  local hint="echo; echo 'UE$1 shell (netns ue$1). Try:  iperf3 -c $SERVER_IP -p 520$1 -t 10 -R  (download), without -R (upload)'"
  [ -n "$INTERNET" ] && hint="$hint; echo 'Internet:  curl -sI https://example.com  (HTTP headers of a real web page)'"
  echo "trap : INT; $hint; sudo ip netns exec ue$1 ping $SERVER_IP; $hint; exec sudo ip netns exec ue$1 bash"
}

# Layout:  cell console (top, full width) / UE console | core log / one UE shell per UE (bottom row).
tmux new-session -d -s "$SESSION" -x 200 -y 50 -n "$MODE" "tail -n +1 -f $RUN/$CELL.out"
tmux set -t "$SESSION" pane-border-status top
tmux set -t "$SESSION" mouse on
tmux select-pane -t "$SESSION:0.0" -T "$CELL ($RUN/$CELL.out)"
if [ "$MODE" = multi ]; then
  tmux split-window -t "$SESSION:0.0" -v -l 55% "tail -n +1 -f $RUN/ue1.out"
  tmux select-pane -T "UE1 console"
  tmux split-window -t "$SESSION:0.1" -h "tail -n +1 -f $RUN/ue2.out"
  tmux select-pane -T "UE2 console"
else
  tmux split-window -t "$SESSION:0.0" -v -l 55% "tail -n +1 -f $RUN/ue.out"
  tmux select-pane -T "UE console"
  tmux split-window -t "$SESSION:0.1" -h "$CORE"
  tmux select-pane -T "core"
fi
tmux split-window -t "$SESSION:0.1" -v -l 50% "bash -c \"$(ue_shell 1)\""
tmux select-pane -T "UE1 shell"
[ "$MODE" = multi ] && { tmux split-window -t "$SESSION:0.3" -v -l 50% "bash -c \"$(ue_shell 2)\""; tmux select-pane -T "UE2 shell"; }

if [ -n "${TMUX:-}" ]; then tmux switch-client -t "$SESSION"; else tmux attach -t "$SESSION"; fi
