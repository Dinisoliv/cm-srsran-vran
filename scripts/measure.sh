#!/usr/bin/env bash
# T7/T10/T18: latency, throughput, fixed-rate UDP, a UDP vs TCP service mix, and CPU use between the UE and
# the core, with the network already up.
# Usage: ./scripts/measure.sh <label>     e.g.  ./scripts/start_4g.sh && ./scripts/measure.sh 4g
# Output: results/<label>/<timestamp>/  meta.txt, summary.csv, and the raw files of each test:
#   ping      ping.txt
#   tcp       iperf_tcp_{dl,ul}_<rep>.json                          TCP for DURATION s each way
#   udp       iperf_udp_{dl,ul}_<rate>_<rep>.json                   UDP at each of UDP_RATES (jitter, loss)
#   mix       iperf_mix_<voice|video>_alone_udp_<rep>.json          the UDP stream on its own (downlink), and
#             iperf_mix_<voice|video>_tcp_{udp,tcp}_<rep>.json      the same stream next to a TCP download
#   (each)    cpu_<run>_{start,end}.txt                             CPU counters around every iperf3 run
#
# DL = core -> UE (iperf3 -R), UL = UE -> core. Run without VIA_GNURADIO: GNU Radio slows the link.
# Env: TESTS (default "ping tcp udp mix"), DURATION, REPS, PING_COUNT, UDP_RATES (default "5M 15M 30M"),
#      UDP_DURATION (s, default 10), MIX_VIDEO_RATE (default 5M), SERVER_IP (5G: 10.45.0.1; CORE=free5gc: 10.60.255.254), OUT.
# With the defaults a run takes about 11 min; TESTS="ping tcp" gives the T7/T10 baseline (~3 min).
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
LABEL="${1:?usage: $0 <label>   (e.g. 4g or 5g)}"

UE_NETNS="${UE_NETNS:-ue1}"
# Core side of the UE's PDN: srsEPC SGi (4G), or ogstun when 4G runs on Open5GS (CORE=open5gs, as start_4g.sh)
# A label starting with 5g means the 5G network, so its default is ogstun's address too.
# CORE=free5gc (T29): the dummy interface that start_free5gc.sh adds, as free5GC has no ogstun.
[ "${CORE:-}" = free5gc ] && SERVER_IP="${SERVER_IP:-10.60.255.254}"
case "$LABEL" in 5g*) SERVER_IP="${SERVER_IP:-10.45.0.1}" ;; esac
if [ "${CORE:-srsepc}" = open5gs ]; then SERVER_IP="${SERVER_IP:-10.45.0.1}"; else SERVER_IP="${SERVER_IP:-172.16.0.1}"; fi
TESTS="${TESTS:-ping tcp udp mix}"
DURATION="${DURATION:-20}"             # seconds per TCP run, and per mix run
REPS="${REPS:-3}"                      # runs per test
PING_COUNT="${PING_COUNT:-100}"        # at 0.2 s interval
UDP_RATES="${UDP_RATES:-5M 15M 30M}"   # from light load to above the 4G uplink capacity (~20 Mbit/s)
UDP_DURATION="${UDP_DURATION:-10}"     # seconds per UDP run
MIX_VIDEO_RATE="${MIX_VIDEO_RATE:-5M}"
# Service profiles for the mix test: voice is G.711-like (64 kbit/s in 160-byte packets, 50 per second).
declare -A MIX=([voice]="-b 64K -l 160" [video]="-b $MIX_VIDEO_RATE")
# Each stream has its own server port, so the core can tell voice from video (voice_qos.sh matches port 5203, T34).
declare -A MIX_PORT=([voice]=5203 [video]=5201)
# Processes whose CPU time is recorded (comm names, summed over PIDs; the Docker core shows up on the host too).
# iperf3 is the test tool itself (its UDP sender can use a whole core to hold the rate). Only the two servers on the
# core side are counted: the UE's client exits before the end snapshot. So it covers the sender in downlink tests only.
# upf, amf, smf: free5GC (T29). Its UPF forwards packets in the kernel (gtp5g), in softirq time that no process is
# charged for, so compare the machine totals from /proc/stat too.
CPU_PROCS="srsepc srsenb srsue gnb srscu srsdu open5gs-upfd open5gs-amfd open5gs-smfd upf amf smf iperf3"

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/$LABEL/$(date +%Y%m%d-%H%M%S)}"   # OUT: set the folder (gain_sweep_4g.sh)
in_ue() { sudo ip netns exec "$UE_NETNS" "$@"; }
want() { case " $TESTS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

if want mix && [ "$DURATION" -lt 8 ]; then
  echo "The mix test needs DURATION >= 8 (the UDP stream runs DURATION-4 s inside the TCP download)." >&2
  exit 1
fi
if ! in_ue ping -c 1 -W 3 "$SERVER_IP" >/dev/null; then
  echo "UE in netns $UE_NETNS cannot reach $SERVER_IP. Is the network up (start_4g.sh)?" >&2
  exit 1
fi
mkdir -p "$OUT"

{
  echo "date=$(date -Iseconds)"
  echo "label=$LABEL server_ip=$SERVER_IP duration=$DURATION reps=$REPS ping_count=$PING_COUNT"
  echo "tests=\"$TESTS\" udp_rates=\"$UDP_RATES\" udp_duration=$UDP_DURATION"
  echo "mix_voice=\"${MIX[voice]}\" port=${MIX_PORT[voice]} mix_video=\"${MIX[video]}\" port=${MIX_PORT[video]}"
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_vendor=$(lscpu | sed -n 's/^Vendor ID: *//p' | head -1) cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  # systemd-detect-virt prints "none" and exits 1 on bare metal, so no "|| echo" fallback
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  # The ZMQ radio is CPU-bound: a power-saving profile can halve the throughput.
  profile=$(powerprofilesctl get 2>/dev/null || tuned-adm active 2>/dev/null | sed 's/.*: //' || true)
  echo "power_profile=${profile:-unknown}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  # 5G: the RLC queue the cell was started with (RLC_QUEUE in start_5g*.sh; "default" = srsRAN's 6172672 bytes)
  if pgrep -x 'gnb|srsdu' >/dev/null; then echo "rlc_queue=$(cat /tmp/srsran-5g/rlc_queue 2>/dev/null || echo unknown)"; fi
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

if want ping; then
  echo "Ping: $PING_COUNT packets..."
  in_ue ping -c "$PING_COUNT" -i 0.2 "$SERVER_IP" > "$OUT/ping.txt"
fi

# Three servers: TCP/UDP tests and the video stream (5201), the TCP download in the mix test (5202), the voice
# stream (5203).
for port in 5201 5202 5203; do iperf3 -s -B "$SERVER_IP" -p "$port" -D --pidfile "$OUT/.iperf3_$port.pid"; done
# A server that could not start (port taken, e.g. by demo.sh's) leaves no pidfile; that must not fail the cleanup.
trap 'for port in 5201 5202 5203; do kill "$(cat "$OUT/.iperf3_$port.pid" 2>/dev/null)" 2>/dev/null || true; rm -f "$OUT/.iperf3_$port.pid"; done' EXIT
sleep 1

cpu_snap() {   # file: time, the machine's /proc/stat line, and utime+stime (ticks) per process in CPU_PROCS
  local p comm st
  {
    echo "time $(date +%s.%N)"
    head -1 /proc/stat
    for p in /proc/[0-9]*; do
      read -r comm 2>/dev/null < "$p/comm" || continue   # the process may have exited since the glob
      case " $CPU_PROCS " in *" $comm "*) ;; *) continue ;; esac
      read -r -a st 2>/dev/null < "$p/stat" || continue
      echo "proc $comm $((st[13] + st[14]))"
    done
  } > "$1"
}
client() {     # file port args...: one iperf3 client in the UE's namespace
  local file=$1 port=$2; shift 2
  # iperf3 exits non-zero on failure but still writes the error into the JSON; keep going.
  in_ue iperf3 -c "$SERVER_IP" -p "$port" -J "$@" > "$file" || true
}
measured() {   # run args...: a command between two CPU snapshots named after the run
  local run=$1; shift
  cpu_snap "$OUT/cpu_${run}_start.txt"; "$@"; cpu_snap "$OUT/cpu_${run}_end.txt"
}
dirflag() { [ "$1" = dl ] && echo -R || true; }

if want tcp; then
  for rep in $(seq "$REPS"); do
    for dir in dl ul; do
      echo "iperf3 TCP $dir, run $rep/$REPS (${DURATION}s)..."
      measured "tcp_${dir}_$rep" client "$OUT/iperf_tcp_${dir}_${rep}.json" 5201 -t "$DURATION" $(dirflag "$dir")
      sleep 2
    done
  done
fi

if want udp; then
  for rep in $(seq "$REPS"); do
    for rate in $UDP_RATES; do
      for dir in dl ul; do
        echo "iperf3 UDP $dir at $rate, run $rep/$REPS (${UDP_DURATION}s)..."
        measured "udp_${dir}_${rate}_$rep" client "$OUT/iperf_udp_${dir}_${rate}_${rep}.json" 5201 \
          -u -b "$rate" -t "$UDP_DURATION" $(dirflag "$dir")
        sleep 2
      done
    done
  done
fi

mix_with_tcp() {   # profile rep: TCP download for DURATION s, the UDP stream inside it from 2 s to DURATION-2 s
  local p=$1 rep=$2
  client "$OUT/iperf_mix_${p}_tcp_tcp_${rep}.json" 5202 -t "$DURATION" -R &
  sleep 2
  # shellcheck disable=SC2086
  client "$OUT/iperf_mix_${p}_tcp_udp_${rep}.json" "${MIX_PORT[$p]}" -u ${MIX[$p]} -t $((DURATION - 4)) -R
  wait
}
if want mix; then
  for rep in $(seq "$REPS"); do
    for p in voice video; do
      echo "Mix: $p downlink alone, run $rep/$REPS ($((DURATION - 4))s)..."
      # shellcheck disable=SC2086
      measured "mix_${p}_alone_$rep" client "$OUT/iperf_mix_${p}_alone_udp_${rep}.json" "${MIX_PORT[$p]}" \
        -u ${MIX[$p]} -t $((DURATION - 4)) -R
      sleep 2
      echo "Mix: $p downlink next to a TCP download, run $rep/$REPS (${DURATION}s)..."
      measured "mix_${p}_tcp_$rep" mix_with_tcp "$p" "$rep"
      sleep 2
    done
  done
fi

python3 - "$OUT" <<'EOF'
import csv, glob, json, os, re, statistics, sys
from collections import defaultdict
out = sys.argv[1]
rows = []

def load(path):  # iperf3 JSON, or {"error": ...}; iperf3 can print a WARNING line before the JSON
    text = open(path).read()
    if "{" not in text:
        return {"error": "no output"}
    return json.loads(text[text.index("{"):])

def udp_stats(end):  # receiver side of a UDP test: Mbit/s, jitter, loss
    s = end["sum"]
    recv = end.get("sum_received", {}).get("bits_per_second")
    mbps = recv / 1e6 if recv is not None else s["bits_per_second"] * (1 - s["lost_percent"] / 100) / 1e6
    return mbps, s["jitter_ms"], s["lost_percent"], s["lost_packets"]

if os.path.exists(os.path.join(out, "ping.txt")):
    ping = open(os.path.join(out, "ping.txt")).read()
    loss = re.search(r"([\d.]+)% packet loss", ping)
    rtt = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", ping)
    rows.append(("ping", "", "loss_pct", loss.group(1) if loss else ""))
    for name, val in zip(("rtt_min_ms", "rtt_avg_ms", "rtt_max_ms", "rtt_mdev_ms"), rtt.groups() if rtt else [""] * 4):
        rows.append(("ping", "", name, val))

for path in sorted(glob.glob(os.path.join(out, "iperf_tcp_*.json"))):
    test, rep = re.search(r"iperf_(tcp_\w+)_(\d+)\.json", path).groups()
    data = load(path)
    if "error" in data:
        rows.append((test, rep, "error", data["error"]))
        continue
    end = data["end"]
    rows.append((test, rep, "mbps", f'{end["sum_received"]["bits_per_second"] / 1e6:.2f}'))
    rows.append((test, rep, "retransmits", end["sum_sent"].get("retransmits", "")))

for path in sorted(glob.glob(os.path.join(out, "iperf_udp_*.json"))):
    test, rep = re.search(r"iperf_(udp_\w+?)_(\d+)\.json", path).groups()
    data = load(path)
    if "error" in data:
        rows.append((test, rep, "error", data["error"]))
        continue
    mbps, jitter, loss, lost = udp_stats(data["end"])
    rows += [(test, rep, "mbps", f"{mbps:.2f}"), (test, rep, "jitter_ms", f"{jitter:.3f}"),
             (test, rep, "loss_pct", f"{loss:.2f}"), (test, rep, "lost_packets", lost)]

for path in sorted(glob.glob(os.path.join(out, "iperf_mix_*_udp_*.json"))):
    test, rep = re.search(r"iperf_(mix_\w+?)_udp_(\d+)\.json", path).groups()
    data = load(path)
    if "error" in data:
        rows.append((test, rep, "error", data["error"]))
    else:
        mbps, jitter, loss, _ = udp_stats(data["end"])
        rows += [(test, rep, "udp_mbps", f"{mbps:.3f}"), (test, rep, "jitter_ms", f"{jitter:.3f}"),
                 (test, rep, "loss_pct", f"{loss:.2f}")]
    tcp = path.replace("_udp_", "_tcp_")
    if os.path.exists(tcp):
        data = load(tcp)
        if "error" in data:
            rows.append((test, rep, "tcp_error", data["error"]))
        else:
            end = data["end"]
            rows.append((test, rep, "tcp_mbps", f'{end["sum_received"]["bits_per_second"] / 1e6:.2f}'))
            rows.append((test, rep, "tcp_retransmits", end["sum_sent"].get("retransmits", "")))

def snap(path):  # time, (busy, total) jiffies of the machine, ticks per process
    t, machine, procs = 0.0, (0, 0), defaultdict(int)
    for line in open(path):
        f = line.split()
        if f[0] == "time":
            t = float(f[1])
        elif f[0] == "cpu":
            v = [int(x) for x in f[1:9]]   # user nice system idle iowait irq softirq steal
            machine = (sum(v) - v[3] - v[4], sum(v))
        elif f[0] == "proc":
            procs[f[1]] += int(f[2])
    return t, machine, procs

clk = os.sysconf("SC_CLK_TCK")
cpu = defaultdict(list)   # (kind of test, process) -> % values, for the printout
for start in sorted(glob.glob(os.path.join(out, "cpu_*_start.txt"))):
    run = os.path.basename(start)[4:-len("_start.txt")]
    end = start.replace("_start.txt", "_end.txt")
    if not os.path.exists(end):
        continue
    test, rep = run.rsplit("_", 1)
    (t0, m0, p0), (t1, m1, p1) = snap(start), snap(end)
    dt = t1 - t0
    if dt <= 0 or m1[1] == m0[1]:
        continue
    total = 100 * (m1[0] - m0[0]) / (m1[1] - m0[1])
    rows.append((test, rep, "cpu_total_pct", f"{total:.1f}"))
    cpu[(test.split("_")[0], "total")].append(total)
    for name in sorted(p1):
        if name in p0:   # a process that started during the run has no start value
            pct = 100 * (p1[name] - p0[name]) / (clk * dt)
            rows.append((test, rep, f"cpu_{name}_pct", f"{pct:.1f}"))
            cpu[(test.split("_")[0], name)].append(pct)

with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(("test", "rep", "metric", "value"))
    w.writerows(rows)

# Short printout: means over the reps.
vals = defaultdict(list)
for test, rep, metric, value in rows:
    try:
        vals[(test, metric)].append(float(value))
    except (TypeError, ValueError):
        pass
mean = lambda k: f"{statistics.mean(vals[k]):.2f}" if vals[k] else "-"
for k in [k for k in vals if k[0] == "ping" or k[0].startswith("tcp_")]:
    if not k[1].startswith("cpu_"):
        print(f"{k[0]:<12} {k[1]:<14} {mean(k)}")
udp_tests = sorted({t for t, m in vals if t.startswith("udp_")}, key=lambda t: (t.split("_")[1], float(re.sub(r"\D", "", t.split("_")[2]) or 0)))
if udp_tests:
    print(f"\n{'UDP':<14}{'Mbit/s':>9}{'jitter ms':>11}{'loss %':>9}")
    for t in udp_tests:
        print(f"{t:<14}{mean((t, 'mbps')):>9}{mean((t, 'jitter_ms')):>11}{mean((t, 'loss_pct')):>9}")
mix_tests = sorted({t for t, m in vals if t.startswith("mix_")})
if mix_tests:
    print(f"\n{'Mix (downlink)':<18}{'UDP Mbit/s':>11}{'jitter ms':>11}{'loss %':>9}{'TCP Mbit/s':>12}")
    for t in mix_tests:
        print(f"{t:<18}{mean((t, 'udp_mbps')):>11}{mean((t, 'jitter_ms')):>11}{mean((t, 'loss_pct')):>9}{mean((t, 'tcp_mbps')):>12}")
if cpu:
    names = sorted({n for _, n in cpu}, key=lambda n: (n != "total", n))
    print(f"\n{'CPU % (mean)':<14}" + "".join(f"{n:>14}" for n in names))
    print("(total: % of the whole machine; processes: % of one core)")
    for kind in sorted({k for k, _ in cpu}):
        print(f"{kind:<14}" + "".join(f"{statistics.mean(cpu[(kind, n)]):>14.1f}" if cpu[(kind, n)] else f"{'-':>14}" for n in names))
EOF
echo "Results: $OUT"
