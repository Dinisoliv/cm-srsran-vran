#!/usr/bin/env bash
# T14: quick check that the networks still work (for example after a pull or a rebuild): for each network,
# start it, ping the core, 5 s of iperf3 each way, stop it, and print PASS or FAIL. About 1 min per network.
# Usage: ./scripts/test.sh [4g] [5g] [multi]   (default: 4g 5g)
# Needs nothing running; Open5GS must be up for 5g and multi. Logs stay in /tmp/srsran-{4g,5g}.
set -uo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO_DIR/scripts"
[ $# -eq 0 ] && set -- 4g 5g
sudo -v
results=()
failed=0

check() {   # name ue server: ping and iperf3 both ways from the UE's namespace
  local name=$1 ue=$2 ip=$3 dl ul
  if ! sudo ip netns exec "ue$ue" ping -c 5 -W 2 "$ip" >/dev/null; then
    results+=("FAIL  $name UE$ue: no ping to $ip"); failed=1; return
  fi
  dl=$(sudo ip netns exec "ue$ue" iperf3 -c "$ip" -p "520$ue" -t 5 -R -J 2>/dev/null |
    python3 -c "import json,sys; print(f\"{json.load(sys.stdin)['end']['sum_received']['bits_per_second']/1e6:.1f}\")" 2>/dev/null)
  ul=$(sudo ip netns exec "ue$ue" iperf3 -c "$ip" -p "520$ue" -t 5 -J 2>/dev/null |
    python3 -c "import json,sys; print(f\"{json.load(sys.stdin)['end']['sum_received']['bits_per_second']/1e6:.1f}\")" 2>/dev/null)
  if [ -n "$dl" ] && [ -n "$ul" ]; then
    results+=("PASS  $name UE$ue: ping ok, DL $dl Mbit/s, UL $ul Mbit/s")
  else
    results+=("FAIL  $name UE$ue: iperf3 failed (DL '${dl:-none}', UL '${ul:-none}')"); failed=1
  fi
}

for net in "$@"; do
  case "$net" in
    4g)    start=start_4g.sh;          stop=stop_4g.sh; ip=172.16.0.1; ues=(1) ;;
    5g)    start=start_5g.sh;          stop=stop_5g.sh; ip=10.45.0.1;  ues=(1) ;;
    multi) start=start_5g_multi_ue.sh; stop=stop_5g.sh; ip=10.45.0.1;  ues=(1 2) ;;
    *) echo "unknown network: $net (use 4g, 5g or multi)" >&2; exit 1 ;;
  esac
  echo "=== $net"
  if ! "$S/$start"; then
    results+=("FAIL  $net: did not start (see the output above)"); failed=1
    "$S/$stop" >/dev/null
    continue
  fi
  for ue in "${ues[@]}"; do sudo iperf3 -s -B "$ip" -p "520$ue" -D --pidfile "/tmp/test_iperf3_$ue.pid"; done
  sleep 1
  for ue in "${ues[@]}"; do check "$net" "$ue" "$ip"; done
  for ue in "${ues[@]}"; do sudo kill "$(sudo cat "/tmp/test_iperf3_$ue.pid")" 2>/dev/null; sudo rm -f "/tmp/test_iperf3_$ue.pid"; done
  "$S/$stop" >/dev/null
done

echo
printf '%s\n' "${results[@]}"
exit "$failed"
