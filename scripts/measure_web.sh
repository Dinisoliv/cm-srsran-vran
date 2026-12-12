#!/usr/bin/env bash
# T20: page-load and video start-up time from the UE to the core-side web service (web_service.sh),
# with the network already up.
# Usage: ./scripts/measure_web.sh <label>    e.g.  ./scripts/start_5g.sh && ./scripts/measure_web.sh 5g
#        a label starting with 5g uses SERVER_IP 10.45.0.1, others 172.16.0.1 (10.45.0.1 with CORE=open5gs)
# Output: results/web/<label>/<timestamp>/  meta.txt, ping.txt, times.csv (every run), summary.csv (medians)
#
# Each run, from inside the UE's namespace, with new TCP connections as on a first visit:
#   page_ms         index.html, then its 14 files over up to 6 parallel connections, as a browser does
#   video_start_ms  the HLS playlist, then the first 2 s segment: when a player could start
#   video_all_ms    the playlist and all 15 segments (30 s of video), one after another
set -euo pipefail

if [ "$(uname -s)" != Linux ]; then
  echo "Runs on Linux. On a Mac, run this inside the VM: limactl shell srsran $0 $*" >&2
  exit 1
fi
LABEL="${1:?usage: $0 <label>   (e.g. 4g or 5g)}"

UE_NETNS="${UE_NETNS:-ue1}"
# Core side of the UE's PDN, as in measure.sh: srsEPC SGi (4G), or ogstun (5G, and 4G with CORE=open5gs)
# A label starting with 5g means the 5G network, so its default is ogstun's address too.
case "$LABEL" in 5g*) SERVER_IP="${SERVER_IP:-10.45.0.1}" ;; esac
if [ "${CORE:-srsepc}" = open5gs ]; then SERVER_IP="${SERVER_IP:-10.45.0.1}"; else SERVER_IP="${SERVER_IP:-172.16.0.1}"; fi
REPS="${REPS:-10}"
PORT="${PORT:-8080}"

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$REPO_DIR/results/web/$LABEL/$(date +%Y%m%d-%H%M%S)}"
URL="http://$SERVER_IP:$PORT"
in_ue() { sudo ip netns exec "$UE_NETNS" "$@"; }

if ! in_ue ping -c 1 -W 3 "$SERVER_IP" >/dev/null; then
  echo "UE in netns $UE_NETNS cannot reach $SERVER_IP. Is the network up? (or set SERVER_IP)" >&2
  exit 1
fi
started_here=0
if ! "$REPO_DIR/scripts/web_service.sh" status >/dev/null; then
  "$REPO_DIR/scripts/web_service.sh" start
  started_here=1
fi
trap '[ "$started_here" = 1 ] && "$REPO_DIR/scripts/web_service.sh" stop >/dev/null' EXIT
mkdir -p "$OUT"

{
  echo "date=$(date -Iseconds)"
  echo "label=$LABEL server=$URL reps=$REPS"
  echo "kernel=$(uname -sr) arch=$(uname -m) cpus=$(nproc)"
  echo "cpu_model=$(lscpu | sed -n 's/^Model name: *//p' | head -1)"
  virt=$(systemd-detect-virt 2>/dev/null || true); echo "virt=${virt:-none}"
  echo "repo_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  grep -v '^#' "$REPO_DIR/config/versions.env"
} > "$OUT/meta.txt"

echo "Ping: 20 packets..."
in_ue ping -c 20 -i 0.2 "$SERVER_IP" > "$OUT/ping.txt"

# The page's files and the video's segments, read from the server itself.
assets=$(curl -s "$URL/index.html" | grep -oE '(href|src)="[^"]+\.(css|js|jpg)"' | sed -E 's/.*="([^"]+)"/\1/')
segments=$(curl -s "$URL/video/index.m3u8" | grep '\.ts$')
page_args=(); for a in $assets; do page_args+=(-o /dev/null "$URL/$a"); done
all_args=(); for s in $segments; do all_args+=(-o /dev/null "$URL/video/$s"); done
first_seg=$(echo "$segments" | head -1)

# The timing runs inside the namespace, so sudo and ip netns do not count.
cat > "$OUT/.run.sh" <<EOF
set -e
ms() { echo \$(( (\$(date +%s%N) - \$1) / 1000000 )); }
t=\$(date +%s%N); curl -sf -o /dev/null "$URL/index.html"
curl -sf --parallel --parallel-max 6 ${page_args[*]}; page=\$(ms \$t)
t=\$(date +%s%N); curl -sf -o /dev/null "$URL/video/index.m3u8" -o /dev/null "$URL/video/$first_seg"; start=\$(ms \$t)
t=\$(date +%s%N); curl -sf -o /dev/null "$URL/video/index.m3u8" ${all_args[*]}; all=\$(ms \$t)
echo "\$page,\$start,\$all"
EOF

echo "run,page_ms,video_start_ms,video_all_ms" > "$OUT/times.csv"
for rep in $(seq "$REPS"); do
  echo "Run $rep/$REPS..."
  echo "$rep,$(in_ue bash "$OUT/.run.sh")" >> "$OUT/times.csv"
  sleep 1
done
rm -f "$OUT/.run.sh"

python3 - "$OUT" <<'EOF'
import csv, os, re, statistics, sys
out = sys.argv[1]
rows = list(csv.DictReader(open(os.path.join(out, "times.csv"))))
ping = open(os.path.join(out, "ping.txt")).read()
rtt = re.search(r"= [\d.]+/([\d.]+)/", ping)
summary = [("ping_avg_ms", rtt.group(1) if rtt else "")]
for m in ("page_ms", "video_start_ms", "video_all_ms"):
    v = [int(r[m]) for r in rows]
    summary += [(f"{m}_median", statistics.median(v)), (f"{m}_min", min(v)), (f"{m}_max", max(v))]
with open(os.path.join(out, "summary.csv"), "w", newline="") as f:
    csv.writer(f).writerows([("metric", "value")] + summary)
for k, v in summary:
    print(f"{k:22} {v}")
EOF
echo "Results: $OUT"
