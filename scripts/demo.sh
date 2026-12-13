#!/usr/bin/env bash
# T14: live demo. Starts the network with one command, then shows it in a tmux layout: the cell's console
# (per-UE metrics, one row per second), the UE console, the core's log, and a shell inside each UE
# that is already pinging the core.
# Usage: ./scripts/demo.sh [5g|4g|multi] [--internet]   (default 5g; multi = 2 UEs, start_5g_multi_ue.sh)
#        --internet: the UEs also reach the Internet (internet.sh, T33); the UE shells show a curl to try
#        ./scripts/demo.sh stop            closes the layout and stops the network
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
case "$INTERNET" in ""|--internet) ;; *) echo "usage: $0 [5g|4g|multi|stop] [--internet]" >&2; exit 1 ;; esac
SESSION=demo
IPERF_PID=/tmp/demo_iperf3_   # + UE number + .pid

if [ "$MODE" = stop ]; then
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  # iperf3 writes its pidfile as root, readable by root only
  for f in "$IPERF_PID"*.pid; do
    [ -e "$f" ] && sudo kill "$(sudo cat "$f")" 2>/dev/null; sudo rm -f "$f"
  done
  if pgrep -x srsenb >/dev/null || pgrep -x srsepc >/dev/null; then "$REPO_DIR/scripts/stop_4g.sh"; fi
  if pgrep -x 'gnb|srsdu|srscu' >/dev/null || pgrep -x srsue >/dev/null; then "$REPO_DIR/scripts/stop_5g.sh"; fi
  exit 0
fi

if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "A demo is already running: tmux attach -t $SESSION (or ./scripts/demo.sh stop)" >&2
  exit 1
fi

case "$MODE" in
  5g)    START=start_5g.sh;          RUN=/tmp/srsran-5g; SERVER_IP=10.45.0.1;  UES=(1) ;;
  multi) START=start_5g_multi_ue.sh; RUN=/tmp/srsran-5g; SERVER_IP=10.45.0.1;  UES=(1 2) ;;
  4g)    START=start_4g.sh;          RUN=/tmp/srsran-4g; SERVER_IP=172.16.0.1; UES=(1) ;;
  *) echo "usage: $0 [5g|4g|multi|stop]" >&2; exit 1 ;;
esac

"$REPO_DIR/scripts/$START"
[ -n "$INTERNET" ] && "$REPO_DIR/scripts/internet.sh" on

# One iperf3 server per UE on the core side (port 520n), so the UE shells can run throughput tests at the
# same time: a server handles one test at a time.
for n in "${UES[@]}"; do sudo iperf3 -s -B "$SERVER_IP" -p "520$n" -D --pidfile "$IPERF_PID$n.pid"; done

# Core log: the AMF and SMF for 5G (registration and PDU session), srsEPC for 4G.
if [ "$MODE" = 4g ]; then
  CORE="tail -n +1 -f $RUN/epc.out"
elif systemctl is-active --quiet open5gs-amfd; then
  CORE="sudo tail -n 20 -f /var/log/open5gs/amf.log /var/log/open5gs/smf.log"
else
  CORE="docker logs -f --tail 20 open5gs-amf"
fi
CELL=$([ "$MODE" = 4g ] && echo enb || echo gnb)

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
