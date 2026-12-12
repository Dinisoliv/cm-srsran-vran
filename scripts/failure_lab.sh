#!/usr/bin/env bash
# T23: failure lab. Break one SIM or network setting per run, on 5G and 4G against Open5GS, and save what the
# network answered: captures, logs and a one-line verdict per case (docs/failures.md).
# Usage: ./scripts/failure_lab.sh [5g|4g|all] [case...]   (default: all, every case)
#   cases: k          wrong K on the SIM
#          opc        wrong OPc on the SIM
#          imsi       a SIM the core does not know (IMSI 001010999999999)
#          plmn-ue    a SIM from another network (IMSI 999700123456780, MCC 999 MNC 70)
#          plmn-cell  the cell announces another network (PLMN 999/70)
#        WAIT=<s> seconds to wait for the UE (default 30); CAPTURE_S=<s> capture length per case (default WAIT+30)
# The faults go in as srsUE/srsENB options, or for 5g plmn-cell in a temporary copy of the 5G scripts and
# config: the subscriber database and config/ are never changed. Needs Open5GS running and srsRAN stopped.
# Output: results/failure_lab/<timestamp>/  summary.txt (one verdict per case), meta.txt, and per <gen>/<case>/:
#   core.pcap (tcpdump on lo: NGAP/S1AP with NAS, Diameter, SBI), ran.pcap (gNB NGAP / eNB S1AP),
#   radio.pcap (gNB/eNB MAC), *.out (console), open5gs.log, reject.txt (scripts/lib/failure_summary.py)
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "srsRAN runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0" >&2
  exit 1
fi

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ALL_CASES=(k opc imsi plmn-ue plmn-cell)
WAIT="${WAIT:-30}"
BAD_K=ffeeddccbbaa99887766554433221100
BAD_OPC=00000000000000000000000000000000
UNKNOWN_IMSI=001010999999999
FOREIGN_IMSI=999700123456780
FOREIGN_MCC=999 FOREIGN_MNC=70
FILTER="sctp or (tcp and not portrange 2000-2999) or udp port 8805 or udp port 2123"   # not the ZMQ samples

usage() { sed -n '4,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1; }
gen_arg="${1:-all}"; [ $# -gt 0 ] && shift
case "$gen_arg" in
  5g|4g) GENS=("$gen_arg") ;;
  all) GENS=(5g 4g) ;;
  *) echo "Unknown generation '$gen_arg'." >&2; usage ;;
esac
CASES=("$@"); [ ${#CASES[@]} -gt 0 ] || CASES=("${ALL_CASES[@]}")
for c in "${CASES[@]}"; do
  [[ " ${ALL_CASES[*]} " == *" $c "* ]] || { echo "Unknown case '$c'." >&2; usage; }
done
[[ "$WAIT" =~ ^[1-9][0-9]*$ ]] && CAPTURE_S="${CAPTURE_S:-$((WAIT + 30))}"
for n in WAIT CAPTURE_S; do
  [[ "${!n}" =~ ^[1-9][0-9]*$ ]] || { echo "$n must be a positive number of seconds, not '${!n}'" >&2; exit 1; }
done
for tool in tcpdump tshark editcap; do
  command -v "$tool" >/dev/null || { echo "$tool is missing: sudo apt install tcpdump tshark" >&2; exit 1; }
done
if pgrep -x 'srsepc|srsenb|srsue|gnb|srsdu|srscu' >/dev/null; then
  echo "srsRAN is already running; stop it with ./scripts/stop_4g.sh or ./scripts/stop_5g.sh" >&2
  exit 1
fi

# Open5GS in Docker (install_open5gs_docker.sh) or as system services: where its logs are.
if [ "$(docker inspect -f '{{.State.Running}}' open5gs-amf 2>/dev/null)" = true ]; then DOCKER=1; else DOCKER=0; fi
core_log() {   # since nf...: the functions' log lines since the given time, without colours
  local since=$1 nf; shift
  for nf in "$@"; do
    echo "===== $nf"
    if [ "$DOCKER" = 1 ]; then docker logs --since "$since" "open5gs-$nf" 2>&1
    else journalctl -u "open5gs-${nf}d" --since "$since" -o cat --no-pager 2>&1; fi
  done | sed 's/\x1b\[[0-9;]*m//g'
}

sudo -v
OUT="$REPO_DIR/results/failure_lab/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
TMP=$(mktemp -d)
GEN=""
cleanup() {
  [ -n "$GEN" ] && "$REPO_DIR/scripts/stop_$GEN.sh" >/dev/null 2>&1
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'echo "Interrupted." >&2; exit 130' INT TERM

# 5G plmn-cell: the 5G start script and config, with the gNB announcing PLMN 999/70 (to the cell and the AMF).
mkdir -p "$TMP/scripts" "$TMP/config"
cp "$REPO_DIR/scripts/start_5g.sh" "$REPO_DIR/scripts/stop_5g.sh" "$TMP/scripts/"
cp -r "$REPO_DIR/config/5g" "$TMP/config/5g"
sed -i "s/\"00101\"/\"${FOREIGN_MCC}${FOREIGN_MNC}\"/g" "$TMP/config/5g/gnb.yaml"

{
  echo "date=$(date -Iseconds)"
  echo "label=failure_lab gens=${GENS[*]} cases=${CASES[*]} wait=$WAIT capture_s=$CAPTURE_S open5gs=$([ "$DOCKER" = 1 ] && echo docker || echo systemd)"
  echo "faults: k=$BAD_K opc=$BAD_OPC imsi=$UNKNOWN_IMSI plmn-ue=$FOREIGN_IMSI plmn-cell=$FOREIGN_MCC/$FOREIGN_MNC"
  echo "kernel=$(uname -sr) arch=$(uname -m)"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

poke() { (echo > /dev/tcp/127.0.0.1/9) 2>/dev/null || true; }   # one packet on lo, so tcpdump sees its -G time is up

for GEN in "${GENS[@]}"; do
  for c in "${CASES[@]}"; do
    d="$OUT/$GEN/$c"; mkdir -p "$d"
    ue=() enb=() start="$REPO_DIR/scripts/start_$GEN.sh"
    case "$c" in
      k) ue=(--usim.k=$BAD_K) ;;
      opc) ue=(--usim.opc=$BAD_OPC) ;;
      imsi) ue=(--usim.imsi=$UNKNOWN_IMSI) ;;
      plmn-ue) ue=(--usim.imsi=$FOREIGN_IMSI) ;;
      plmn-cell) if [ "$GEN" = 5g ]; then start="$TMP/scripts/start_5g.sh"
                 else enb=(--enb.mcc=$FOREIGN_MCC --enb.mnc=$FOREIGN_MNC); fi ;;
    esac
    echo "=== $GEN $c (${CAPTURE_S}s)"
    sudo rm -f /tmp/gnb_ngap.pcap /tmp/gnb_mac.pcap /tmp/enb_s1ap.pcap /tmp/enb_mac.pcap   # no earlier case's
    since=$(date -u +%Y-%m-%dT%H:%M:%SZ); t0=$SECONDS
    # tcpdump stops itself after CAPTURE_S (-G with -W 1): Ubuntu's AppArmor profile may refuse it signals.
    # -Z root: with -G it opens the file after dropping to its own user, which cannot write here.
    sudo tcpdump -i lo -U -s 0 -Z root -G "$CAPTURE_S" -W 1 -w "$d/core.pcap" "$FILTER" 2>/dev/null &
    tcpdump_pid=$!
    sleep 2
    rc=0
    if [ "$GEN" = 5g ]; then
      UE_ARGS="${ue[*]:-}" ATTACH_TIMEOUT="$WAIT" "$start" > "$d/start.txt" 2>&1 || rc=$?
    else
      CORE=open5gs UE_ARGS="${ue[*]:-}" ENB_ARGS="${enb[*]:-}" ATTACH_TIMEOUT="$WAIT" "$start" > "$d/start.txt" 2>&1 || rc=$?
    fi
    "$REPO_DIR/scripts/stop_$GEN.sh" >/dev/null 2>&1 || true
    while [ -d "/proc/$tcpdump_pid" ]; do   # (sudo runs as root: kill -0 would not be allowed)
      [ $((SECONDS - t0)) -gt $((CAPTURE_S + 30)) ] && { echo "tcpdump did not stop after ${CAPTURE_S}s" >&2; break; }
      poke; sleep 1
    done
    if [ "$GEN" = 5g ]; then
      cp /tmp/srsran-5g/*.out "$d/" 2>/dev/null || true
      sudo cp /tmp/gnb_ngap.pcap "$d/ran.pcap" 2>/dev/null || true
      sudo cp /tmp/gnb_mac.pcap "$d/radio.pcap" 2>/dev/null || true
      core_log "$since" amf ausf udm udr > "$d/open5gs.log" || true   # logs are a bonus, not a reason to stop
    else
      cp /tmp/srsran-4g/*.out "$d/" 2>/dev/null || true
      sudo cp /tmp/enb_s1ap.pcap "$d/ran.pcap" 2>/dev/null || true
      sudo cp /tmp/enb_mac.pcap "$d/radio.pcap" 2>/dev/null || true
      core_log "$since" mme hss > "$d/open5gs.log" || true
    fi
    sudo chown -R "$(id -u):$(id -g)" "$d"
    python3 "$REPO_DIR/scripts/lib/failure_summary.py" "$d/core.pcap" > "$d/reject.txt" ||
      echo "Result: could not read core.pcap" >> "$d/reject.txt"
    verdict=$(tail -1 "$d/reject.txt")
    if [ "$rc" = 0 ]; then
      verdict="Result: no reject (UE registered): the fault had no effect"
      echo "$verdict" >> "$d/reject.txt"
      echo "Warning: $GEN $c: the UE registered" >&2
    fi
    echo "$GEN $c: $verdict" | tee -a "$OUT/summary.txt"
  done
  "$REPO_DIR/scripts/stop_$GEN.sh" >/dev/null 2>&1 || true
done
GEN=""
echo "Results: $OUT"
