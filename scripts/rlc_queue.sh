#!/usr/bin/env bash
# T18/T29 follow-up: is the voice jitter next to a TCP download caused by the gNB's RLC queue?
# The default bearer (5QI 9, RLC AM) has a TX queue of 16384 SDUs / 6172672 bytes (srsRAN's default). For each
# byte limit given, the 5G network is started with that limit (a second -c file with a qos: entry for 5QI 9, the
# rest as srsRAN's configs/qos.yml), then:
#   load    a 25 s TCP download with ping (0.2 s) running for 20 s of it; the gNB's dl_bs (bytes queued for the UE)
#           from its console metrics, once a second
#   (rest)  measure.sh with TESTS="ping tcp mix": idle ping, TCP each way, voice/video next to a TCP download
# Usage: ./scripts/rlc_queue.sh [bytes ...]   default: 6172672 1048576 262144 65536 (~7 min each)
#        Open5GS running, srsRAN stopped. DURATION, REPS as in measure.sh.
# Output: results/rlc_queue/<timestamp>/q<bytes>/  qos.yaml, ping_load.txt, tcp_load.json, gnb_metrics_load.txt,
#         and measure.sh's files; summary.csv (one row per limit) in the top folder.
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/rlc_queue/$(date +%Y%m%d-%H%M%S)}"
QUEUES=("$@"); [ "${#QUEUES[@]}" -gt 0 ] || QUEUES=(6172672 1048576 262144 65536)
SERVER_IP=10.45.0.1
LOAD_PORT=5210
trap '"$REPO_DIR/scripts/stop_5g.sh" >/dev/null 2>&1 || true; pkill -F "$OUT/.iperf3_load.pid" 2>/dev/null || true' EXIT
sudo -v
mkdir -p "$OUT"

for q in "${QUEUES[@]}"; do
  echo "=== RLC queue $q bytes"
  dir="$OUT/q$q"; mkdir -p "$dir"
  cat > "$dir/qos.yaml" <<EOF
# 5QI 9 as srsRAN's default (configs/qos.yml), with the RLC AM TX queue limited to $q bytes
qos:
  - five_qi: 9
    pdcp:
      tx: {sn: 18, discard_timer: -1, status_report_required: false}
      rx: {sn: 18, t_reordering: 220, out_of_order_delivery: false}
    f1u_cu_up: {backoff_timer: 10}
    f1u_du: {backoff_timer: 10}
    rlc:
      mode: am
      am:
        tx: {sn: 18, t-poll-retransmit: 100, max-retx-threshold: 32, poll-pdu: 16, poll-byte: -1, queue-size: 16384, queue-bytes: $q}
        rx: {sn: 18, t-reassembly: 20, t-status-prohibit: 10}
EOF
  GNB_ARGS="-c $dir/qos.yaml" "$REPO_DIR/scripts/start_5g.sh"

  # Ping under load: what a voice packet waits for behind the TCP download.
  iperf3 -s -B "$SERVER_IP" -p "$LOAD_PORT" -D --pidfile "$OUT/.iperf3_load.pid"
  sleep 1
  n0=$(wc -l < /tmp/srsran-5g/gnb.out)
  sudo ip netns exec ue1 iperf3 -c "$SERVER_IP" -p "$LOAD_PORT" -R -t 25 -J > "$dir/tcp_load.json" &
  sleep 3
  sudo ip netns exec ue1 ping -c 100 -i 0.2 "$SERVER_IP" > "$dir/ping_load.txt" || true
  wait
  tail -n +"$n0" /tmp/srsran-5g/gnb.out > "$dir/gnb_metrics_load.txt"
  pkill -F "$OUT/.iperf3_load.pid" || true

  TESTS="${TESTS:-ping tcp mix}" OUT="$dir" SERVER_IP="$SERVER_IP" "$REPO_DIR/scripts/measure.sh" 5g_rlc_queue
  "$REPO_DIR/scripts/stop_5g.sh"
done

python3 - "$OUT" "${QUEUES[@]}" <<'EOF'
import csv, json, os, re, statistics, sys
out, queues = sys.argv[1], sys.argv[2:]

def num(s):   # gNB console numbers: 1.2k, 3.4M
    mult = {"k": 1e3, "M": 1e6, "G": 1e9}
    return float(s[:-1]) * mult[s[-1]] if s[-1] in mult else float(s)

rows = []
for q in queues:
    d = os.path.join(out, f"q{q}")
    s = {}
    for r in csv.DictReader(open(os.path.join(d, "summary.csv"))):
        s.setdefault((r["test"], r["metric"]), []).append(float(r["value"]))
    mean = lambda t, m: statistics.mean(s[(t, m)]) if (t, m) in s else float("nan")
    rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/", open(os.path.join(d, "ping_load.txt")).read())
    load = json.load(open(os.path.join(d, "tcp_load.json")))
    # dl_bs is the 11th field of a per-UE row: pci rnti | cqi ri mcs brate ok nok % dl_bs | ...
    bs = sorted(num(f[10]) for f in (l.split() for l in open(os.path.join(d, "gnb_metrics_load.txt")))
                if len(f) > 10 and f[2] == "|" and f[0].isdigit() and num(f[6]) > 1e6)
    rows.append({
        "queue_bytes": q,
        "dl_bs_median_kB": f"{bs[len(bs) // 2] / 1e3:.0f}" if bs else "",
        "dl_bs_max_kB": f"{bs[-1] / 1e3:.0f}" if bs else "",
        "ping_load_avg_ms": rtt.group(2) if rtt else "",
        "ping_load_max_ms": rtt.group(3) if rtt else "",
        "tcp_load_mbps": f"{load['end']['sum_received']['bits_per_second'] / 1e6:.2f}",
        "ping_idle_avg_ms": f"{mean('ping', 'rtt_avg_ms'):.1f}",
        "tcp_dl_mbps": f"{mean('tcp_dl', 'mbps'):.2f}",
        "tcp_ul_mbps": f"{mean('tcp_ul', 'mbps'):.2f}",
        "voice_tcp_jitter_ms": f"{mean('mix_voice_tcp', 'jitter_ms'):.2f}",
        "voice_tcp_loss_pct": f"{mean('mix_voice_tcp', 'loss_pct'):.2f}",
        "video_tcp_jitter_ms": f"{mean('mix_video_tcp', 'jitter_ms'):.2f}",
        "video_tcp_loss_pct": f"{mean('mix_video_tcp', 'loss_pct'):.2f}",
        "mix_tcp_mbps": f"{mean('mix_voice_tcp', 'tcp_mbps'):.2f}",
    })
with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]))
    w.writeheader(); w.writerows(rows)
for k in rows[0]:
    print(f"{k:<22}" + "".join(f"{r[k]:>12}" for r in rows))
print(f"Results: {out}")
EOF
